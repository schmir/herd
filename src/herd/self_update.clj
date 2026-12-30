; Replacing the running herd with the latest release, or one named.
;
; curl downloads, tar unpacks and sha256sum, shasum or sha256 checks, as herd
; runs git and jj.
(ns herd.self-update
  (:require [babashka.fs :as fs]
            [clojure.data.json :as json]
            [clojure.string :as string]
            [clozy.process :as clozy-process]
            [herd.platform :as platform]
            [herd.process :as process]
            [herd.util :as u]))

(def default-releases-url
  "Where GitHub describes the releases of herd, unless HERD_RELEASES_URL
  names another."
  "https://api.github.com/repos/schmir/herd/releases")

(defn releases-url []
  (u/trimr-chars (or (not-empty (getenv "HERD_RELEASES_URL")) default-releases-url) "/"))

(defn- tag-char? [c]
  (or (u/includes? "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_._+-" c)))

(defn release-tag
  "The tag of the release that `version` names: the tag itself, or a version
  number without the v that the tags start with. Raise when it cannot be a
  tag."
  [version]
  (when-not (and (not (empty? version)) (every? tag-char? version))
    (u/fail (u/describe version) " is not a release version"))
  (if (u/includes? "0123456789" (subs version 0 1)) (str "v" version) version))

(defn release-url [base tag]
  (if tag (str base "/tags/" tag) (str base "/latest")))

(defn archive-name [tag platform-name]
  (str "herd-" tag "-" platform-name ".tar.gz"))

(defn checksums-name [tag]
  (str "herd-" tag "-SHA256SUMS"))

(defn executable-member
  "The member of the release archive that is the herd executable, in a
  directory with the name of the archive."
  [archive]
  (str (fs/strip-ext archive {:ext "tar.gz"}) "/herd"))

(defn release-assets
  "The tag and the download URLs by asset name that `text`, a GitHub release
  description in JSON, holds, as {:tag :assets}."
  [text]
  (let [release (try (json/read-str text)
                     (catch e (u/fail "the release description is not JSON")))
        tag (when (map? release) (get release "tag_name"))]
    (when-not (string? tag)
      (u/fail "the release description names no tag"))
    {:tag tag
     :assets (into {}
                   (keep (fn [asset]
                           (when (and (map? asset) (string? (get asset "name")))
                             [(get asset "name") (get asset "browser_download_url")])))
                   (get release "assets" []))}))

(defn expected-checksum
  "The SHA-256 that `sums`, the text of a sha256sum file, gives for the file
  `name`, or nil."
  [sums file-name]
  (some (fn [line]
          (let [[hash file] (string/split (string/trim line) " " 2)]
            ; sha256sum marks a file it read in binary mode with a *.
            (when (and file (= file-name (u/triml-chars file " *")))
              hash)))
        (string/split sums "\n")))

(defn- run-program
  "Run `args` and return its stdout, or raise that `what` failed with its
  stderr. `input`, if given, is what the program reads."
  [what args input]
  (let [result (process/capture args (if input {:in input} {}))]
    (when-not (zero? (:status result))
      (u/fail what " failed: " (string/trim (:err result))))
    (:out result)))

(defn- program [program-name]
  (or (fs/which program-name)
      (u/fail program-name " was not found on PATH")))

; HTTPS, and file for a release laid out on disk; --proto-redir keeps a
; redirect from leaving them.
(def- curl-flags ["-fsSL" "--proto" "=https,file" "--proto-redir" "=https,file"])

(defn github-token
  "The GitHub token in GH_TOKEN or else GITHUB_TOKEN, or nil."
  []
  (some (comp not-empty getenv) ["GH_TOKEN" "GITHUB_TOKEN"]))

(defn authorization
  "The curl configuration that sends `token` with a request for `url`, or
  nil when there is no token or the URL is not the API of GitHub."
  [url token]
  (when (and token (u/starts? url "https://api.github.com/"))
    (let [quoted (string/replace (string/replace token "\\" "\\\\") "\"" "\\\"")]
      (str "header = \"Authorization: Bearer " quoted "\"\n"))))

(defn fetch
  "The body at `url`, or raise. A GitHub token goes to curl on its standard
  input, not on its command line, where any user could read it."
  [url]
  (let [config (authorization url (github-token))]
    (run-program (str "downloading " url)
                 (vec (concat [(program "curl")] curl-flags (if config ["-K" "-"] []) [url]))
                 config)))

(defn- curl-diagnostic
  "The last message that curl printed in `text`, or an empty string."
  [text]
  (let [at (string/last-index-of text "curl:")]
    (if at (string/trim (subs text at)) "")))

(defn- wait-exit [pid]
  (loop [delay 1]
    (let [status (os/wait-pid pid)]
      (if (nil? status)
        (do (sleep delay) (recur (min 50 (* 2 delay))))
        status))))

(defn download
  "Write what is at `url` to `dest`, or raise. The standard error of curl is
  kept for the error, and passed on as it comes when `progress` is true."
  [url dest progress]
  (let [args [(program "curl") "-fL" (if progress "--progress-bar" "-sS")
              "--proto" "=https,file" "--proto-redir" "=https,file"
              "-o" dest url]
        child (os/spawn args {:out :null})
        fd (:err child)
        diagnostics (loop [chunks []]
                      (let [r (os/read-fd fd)]
                        (cond
                          (nil? r)
                            (string/join chunks)
                          (= r :again)
                            (do (wait-fd fd 1) (recur chunks))
                          :else
                            (do (when progress (eprint r) (flush))
                                (recur (conj chunks r))))))
        _ (os/close-fd fd)
        status (wait-exit (:pid child))]
    (when-not (zero? status)
      (let [said (curl-diagnostic diagnostics)]
        (u/fail "downloading " url " failed" (if (empty? said) "" (str ": " said)))))))

(defn failure-hint
  "What to add to the error `err` of a request for `url` when the GitHub API
  answered it with a status that a token explains, or an empty string."
  [err url token]
  (let [status? (fn [& codes] (some (fn [code] (u/includes? err (str "error: " code))) codes))]
    (cond
      (not (u/starts? url "https://api.github.com/"))
        ""
      (and token (status? "401"))
        "; GitHub rejected the token in GH_TOKEN or GITHUB_TOKEN"
      (and (nil? token) (status? "403" "429"))
        "; GitHub may be limiting requests, set GH_TOKEN or GITHUB_TOKEN to send a token"
      :else
        "")))

(defn sha256
  "The SHA-256 of `file` in hex."
  [file]
  (let [args (if-let [sha256sum (fs/which "sha256sum")]
               [sha256sum file]
               (if-let [shasum (fs/which "shasum")]
                 [shasum "-a" "256" file]
                 (if-let [sha (fs/which "sha256")]
                   [sha "-q" file]
                   (u/fail "neither sha256sum, shasum nor sha256 was found on PATH"))))]
    (first (string/split (string/trim (run-program "checksumming" args nil)) " "))))

(defn own-executable
  "The file that herd runs from, with its links resolved, so the update
  replaces the file a link leads to."
  []
  (os/realpath (os/exe)))

(def- uv-package "herd-cli")

(defn uv-tool-install?
  "Whether `executable` is in a tool environment of uv, which has a
  pyvenv.cfg and a uv-receipt.toml beside its bin directory."
  [executable]
  (let [environment (fs/parent (fs/parent executable))]
    (boolean (and (fs/exists? (fs/path environment "pyvenv.cfg"))
                  (fs/exists? (fs/path environment "uv-receipt.toml"))))))

(defn- update-from-release
  [current-version executable version report]
  (let [requested (when version (release-tag version))
        platform-name (or (platform/platform-name (os/name) (os/arch))
                          (u/fail "there is no release binary for " (os/name) "-" (os/arch)))
        url (release-url (releases-url) requested)
        _ (u/errln "Downloading " url)
        description (try (fetch url)
                         (catch e
                           (let [err (u/message e)]
                             (u/fail
                              (if requested (str "cannot find release " requested ": " err) err)
                              (failure-hint err url (github-token))))))
        {tag :tag assets :assets} (release-assets description)]
    (when (and requested (not= tag requested))
      (u/fail "asked for release " requested ", but the description is of " tag))
    (if (= tag current-version)
      (do (report "herd "
                  tag
                  (if requested " is already installed" " is already the latest release"))
          :current)
      (let [archive (archive-name tag platform-name)
            sums (checksums-name tag)]
        (doseq [n [archive sums]]
          (when-not (string? (get assets n))
            (u/fail "release " tag " has no " n)))
        ; Staged beside the executable, so the rename stays on one file system.
        (let [staging (str (fs/path (fs/parent executable) (str ".herd-update-" (os/pid))))]
          (os/rm-rf staging)
          (try (os/mkdir staging)
               (catch e (u/fail "cannot write to " (fs/parent executable) ": " (u/message e))))
          (try
            (let [archive-path (str (fs/path staging archive))
                  sums-path (str (fs/path staging sums))]
              (u/errln "Downloading " (get assets sums))
              (download (get assets sums) sums-path false)
              (u/errln "Downloading " (get assets archive))
              (download (get assets archive) archive-path true)
              (let [expected (expected-checksum (slurp sums-path) archive)]
                (when-not expected
                  (u/fail sums " has no checksum for " archive))
                (when-not (= expected (sha256 archive-path))
                  (u/fail archive " does not match its checksum in " sums)))
              (let [member (executable-member archive)]
                (when-not (some #{member}
                                (string/split (run-program (str "reading " archive)
                                                           [(program "tar") "-tzf" archive-path]
                                                           nil)
                                              "\n"))
                  (u/fail archive " holds no " member))
                (run-program (str "unpacking " archive)
                             [(program "tar") "-xzf" archive-path "-C" staging member]
                             nil)
                (let [unpacked (str (fs/path staging member))]
                  (when-not (fs/regular-file? unpacked {:nofollow-links true})
                    (u/fail archive " holds no herd executable"))
                  (os/chmod unpacked "755")
                  ; A binary that does not run here is caught before it
                  ; replaces one that does.
                  (let [answer (try (process/capture [unpacked "--version"])
                                    (catch e {:status 1 :out "" :err (u/message e)}))
                        expected-version (str "herd " tag)
                        reported (string/trim (:out answer))]
                    (when-not (zero? (:status answer))
                      (let [said (string/trim (str (:out answer) (:err answer)))]
                        (u/fail "the herd in " archive
                                " does not run here: "
                                (if (empty? said) (str "it exited " (:status answer)) said))))
                    (when-not (= expected-version reported)
                      (u/fail "the herd in " archive
                              " reports "
                              (u/describe reported)
                              ", not " expected-version))
                    (os/rename unpacked executable)))))
            (finally (os/rm-rf staging))))
        (report "Updated herd " current-version " to " tag ": " executable)
        :updated))))

(defn uv-package-version
  "The version to give uv for the release that `version` names: the tag
  without its v."
  [version]
  (let [tag (release-tag version)]
    (if (and (u/starts? tag "v") (> (count tag) 1) (u/includes? "0123456789" (subs tag 1 2)))
      (subs tag 1)
      tag)))

(defn- update-with-uv [version]
  (let [uv (program "uv")
        args (if version
               [uv "tool" "install" "--force" (str uv-package "==" (uv-package-version version))]
               [uv "tool" "install" "--force" (str uv-package "@latest")])]
    (u/errln "Running uv " (string/join " " (rest args)))
    (let [status (clozy-process/run args)]
      (when-not (zero? status)
        (u/fail "uv exited with status " status)))
    :updated))

(defn update-executable
  "Replace the herd at `executable` with the release that `version` names,
  or the latest release, unless it is `current-version` already. A herd that
  uv installed is updated by uv."
  [current-version executable version]
  (let [report (fn [& parts] (println (apply str parts)) (flush))]
    (if (uv-tool-install? executable)
      (update-with-uv version)
      (update-from-release current-version executable version report))))
