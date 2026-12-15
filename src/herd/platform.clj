; The names of the platforms that herd is released for.
(ns herd.platform)

(defn platform-name
  "The release platform name for `os` and `arch`, as os/name and os/arch
  name them, or nil when no release is built for it."
  [os arch]
  (get {["linux" "x86_64"] "linux-x86_64"
        ["linux" "aarch64"] "linux-aarch64"
        ["macos" "aarch64"] "macos-arm64"
        ["macos" "x86_64"] "macos-x86_64"
        ["openbsd" "x86_64"] "openbsd-amd64"
        ["openbsd" "aarch64"] "openbsd-arm64"
        ["freebsd" "x86_64"] "freebsd-amd64"
        ["freebsd" "aarch64"] "freebsd-arm64"}
       [os arch]))
