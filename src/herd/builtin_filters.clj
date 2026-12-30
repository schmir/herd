; The filters that herd has without any settings.
(ns herd.builtin-filters
  (:require [clojure.string :as string]
            [herd.checkout :as checkout]
            [herd.glob :as glob]
            [herd.named-filters :as named-filters]
            [herd.sample :as sample]
            [herd.stages :as stages]
            [herd.util :as u]))

(defn- scalar-text
  "The text of `value` when it is a string, number or boolean, else nil."
  [value]
  (when (or (string? value) (number? value) (boolean? value))
    (str value)))

(defn- split-pair [text]
  (when-let [at (string/index-of text "=")]
    [(subs text 0 at) (subs text (inc at))]))

(def registry
  "The built-in filters: list filters, and the checkout filters dirty and
  clean. A filter of the same name in the settings of the user replaces the
  built-in one."
  (merge
   {"dirty" (stages/state-filter :dirty "Checkouts with changes that nobody has committed")
    "clean" (stages/state-filter :clean "Checkouts with no changes that nobody has committed")}
   (update-vals
    {"vcs"
     {:doc "Repositories that use the VCS NAME: vcs:git or vcs:jj"
      ; The function takes the default VCS first, the VCS that the row gives
      ; to an entry that sets none, or nil.
      :context? true
      :value (fn [default-vcs entry vcs-name]
               (let [own (get entry "vcs")]
                 (= vcs-name (if (string? own) own (or default-vcs "git")))))}

     "path"
     {:doc "Repositories whose path matches the glob: path:team/*"
      :value (fn [entry pattern] (glob/match? pattern (str (get entry "path" ""))))}

     "url"
     {:doc "Repositories with a clone URL that matches the glob: url:**github.com**"
      :value (fn [entry pattern]
               (boolean (some (fn [key]
                                (let [url (get entry key)]
                                  (and (string? url) (glob/match? pattern url))))
                              ["clone_url" "ssh_url"])))}

     "sample"
     {:doc "A stable share by clone URL: sample:PERCENT or sample:LOW:HIGH"
      :value (fn [entry text]
               (let [url (get entry (checkout/url-key entry))]
                 (when-not (string? url)
                   (u/fail "an entry has no clone_url or ssh_url to sample"))
                 (sample/in-sample? url (sample/parse text))))}

     "field"
     {:doc "Repositories with a field that matches the glob: field:KEY=GLOB"
      :value (fn [entry pair]
               (let [[key pattern] (or (split-pair pair) (u/fail "field needs KEY=GLOB"))]
                 (if-let [text (scalar-text (get entry key))]
                   (glob/match? pattern text)
                   false)))}}
    named-filters/function-filter)))
