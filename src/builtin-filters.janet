# The filters that herd has without any settings.

(import ./checkout)
(import ./glob)
(import ./sample)

(defn- scalar-text
  "The text of the scalar `value`, or nil when it is not a string, number or boolean."
  [value]
  (when (or (string? value) (number? value) (boolean? value))
    (string value)))

(defn- split-pair
  "Split `text` at its first \"=\" into [key value], or return nil without one."
  [text]
  (when-let [at (string/find "=" text)]
    [(string/slice text 0 at) (string/slice text (+ at 1))]))

(def registry
  ``The built-in filters, as registry entries. A list filter has its function
  in `:value`. A checkout filter has a shell command for each VCS. A filter of
  the same name in the settings of the user replaces the built-in one.

  A checkout filter does not match when its VCS fails, since it cannot say
  that the checkout has or has not changes. jj is not told to leave the
  working copy alone, since it would then miss edits it has not yet
  snapshotted.``
  {"dirty"
   {:doc "Checkouts with uncommitted changes"
    :sh-git `out=$(git status --porcelain) && test -n "$out"`
    :sh-jj `out=$(jj log -r @ --no-graph -T empty) && test "$out" = false`}

   "clean"
   {:doc "Checkouts without uncommitted changes"
    :sh-git `out=$(git status --porcelain) && test -z "$out"`
    :sh-jj `out=$(jj log -r @ --no-graph -T empty) && test "$out" = true`}

   "vcs"
   {:doc "Repositories that use the VCS NAME: vcs:git or vcs:jj"
    :value (fn [entry name]
             (def own (get entry "vcs"))
             (= name (if (string? own) own (or (dyn :herd-default-vcs) "git"))))}

   "path"
   {:doc "Repositories whose path matches the glob: path:team/*"
    :value (fn [entry pattern] (glob/match? pattern (string (get entry "path" ""))))}

   "url"
   {:doc "Repositories with a clone URL that matches the glob: url:**github.com**"
    :value (fn [entry pattern]
             (truthy? (some (fn [key]
                              (def url (get entry key))
                              (and (string? url) (glob/match? pattern url)))
                            ["clone_url" "ssh_url"])))}

   "sample"
   {:doc "A stable share by clone URL hash: sample:PERCENT or sample:LOW:HIGH"
    :value (fn [entry text]
             (def range (try (sample/parse text)
                          ([err] (error (string "invalid sample " (describe text) ": " err)))))
             (def url (get entry (checkout/url-key entry)))
             (and (string? url) (sample/sampled? url range)))}

   "field"
   {:doc "Repositories with a field that matches the glob: field:KEY=GLOB"
    :value (fn [entry pair]
             (def [key pattern] (or (split-pair pair)
                                    (error "field needs KEY=GLOB")))
             (if-let [text (scalar-text (get entry key))]
               (glob/match? pattern text)
               false))}})
