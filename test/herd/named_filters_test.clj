(ns herd.named-filters-test
  (:require [clojure.test :refer [deftest is testing]]
            [herd.builtin-filters :as builtin-filters]
            [herd.named-filters :as named-filters]))

(deftest split-call
  (testing "a name without a colon has no call"
    (is (nil? (named-filters/split-call "dirty")))
    (is (nil? (named-filters/split-call ""))))
  (testing "after a single colon, spaces separate the arguments"
    (is (= ["name" ["a"]] (named-filters/split-call "name:a")))
    (is (= ["name" ["a" "b"]] (named-filters/split-call "name:a b"))))
  (testing "an empty argument is dropped"
    (is (= ["name" []] (named-filters/split-call "name:")))
    (is (= ["name" ["a" "b"]] (named-filters/split-call "name:a   b"))))
  (testing "a longer run of colons separates the arguments"
    (is (= ["name" ["a b" "c"]] (named-filters/split-call "name::a b::c")))
    (is (= ["name" ["a" ":b"]] (named-filters/split-call "name:::a::::b")))
    (is (= ["name" ["a" "b"]] (named-filters/split-call "name:::a::::::b")))
    (is (= ["name" []] (named-filters/split-call "name::"))))
  (testing "only the first run of colons counts"
    (is (= ["name" ["a:b"]] (named-filters/split-call "name:a:b"))))
  (testing "an empty name is kept"
    (is (= ["" ["a"]] (named-filters/split-call ":a"))))
  (testing "a newline is an ordinary character"
    (is (= ["name" ["a\nb"]] (named-filters/split-call "name:a\nb")))
    (is (= ["na\nme" ["a"]] (named-filters/split-call "na\nme:a")))))

(def registry
  (merge builtin-filters/registry
         {"web" (named-filters/function-filter
                 {:value (fn [entry] (= "web" (get entry "group")))})
          "named" (named-filters/function-filter
                   {:value (fn [entry name] (= name (get entry "path")))})
          "boom" (named-filters/function-filter
                  {:value (fn [entry] (throw (ex-info "boom" {})))})
          "api-and-web" (named-filters/use-filter ["named:api" "web"] nil)
          "api-or-web" (named-filters/any-filter ["named:api" "web"] nil)}))

(def entries
  [{"path" "api" "group" "web"}
   {"path" "db" "group" "data"}
   {"path" "site" "group" "web" "vcs" "jj"}])

(defn- narrowed-paths [row-steps command-line-steps default-vcs]
  (mapv (fn [entry] (get entry "path"))
        (named-filters/narrow registry entries row-steps command-line-steps default-vcs)))

(deftest narrow
  (testing "without steps the entries stay as they are"
    (is (= entries (named-filters/narrow registry entries [] [] nil))))
  (testing "the row steps and then the command line steps all apply"
    (is (= ["api" "site"] (narrowed-paths [(named-filters/step "web")] [] nil)))
    (is
     (= ["api"]
        (narrowed-paths [(named-filters/step "web")] [(named-filters/row-step "named:api")] nil))))
  (testing "an exclusion keeps what the filter leaves out"
    (is (= ["db"] (narrowed-paths [] [(named-filters/step "web" true)] nil))))
  (testing "a step is not asked about an entry that an earlier step rejected"
    (is (= ["db"] (narrowed-paths [(named-filters/row-step "named:db")] [] nil)))
    (is (= []
           (narrowed-paths [(named-filters/row-step "named:none")]
                           [(named-filters/step "boom")]
                           nil))))
  (testing "a filter with :use keeps what all its steps keep"
    (is (= ["api"] (narrowed-paths [] [(named-filters/step "api-and-web")] nil)))
    (is (= ["db" "site"] (narrowed-paths [] [(named-filters/step "api-and-web" true)] nil))))
  (testing "the vcs filter reads the VCS that the row gives an entry that sets none"
    (is (= ["api" "db"] (narrowed-paths [] [(named-filters/row-step "vcs:git")] nil)))
    (is (= ["site"] (narrowed-paths [] [(named-filters/row-step "vcs:jj")] "git")))
    (is (= ["api" "db" "site"] (narrowed-paths [] [(named-filters/row-step "vcs:jj")] "jj")))))

(def made
  (named-filters/validate-registry
   {"mine" {:clj '(fn [entry] true) :doc "Mine."}
    "healthy" {:sh "test -f .healthy"}
    "by-vcs" {:sh-git "git status" :sh-jj "jj st"}
    "both" {:use ["mine" "!web"]}}))

(deftest filter-kinds
  (let [all (merge registry made)]
    (testing "a function or :use is a list filter, and a command is a checkout filter"
      (is (named-filters/list-filter? all "mine"))
      (is (named-filters/list-filter? all "both"))
      (is (named-filters/list-filter? all "vcs"))
      (is (named-filters/checkout-filter? all "healthy"))
      (is (named-filters/checkout-filter? all "by-vcs")))
    (testing "no filter is both kinds, and an unknown name is neither"
      (is (not (named-filters/checkout-filter? all "mine")))
      (is (not (named-filters/list-filter? all "healthy")))
      (is (not (named-filters/list-filter? all "nothing")))
      (is (not (named-filters/checkout-filter? all "nothing"))))
    (testing "completion shows the :doc, or else what the filter stands for"
      (let [described (named-filters/descriptions all)]
        (is (= "Mine." (get described "mine")))
        (is (= "test -f .healthy" (get described "healthy")))
        (is (= "jj st" (get described "by-vcs")))
        (is (= "mine !web" (get described "both")))))
    (testing "filters that use each other in a cycle are an error"
      (let [cyclic (named-filters/validate-registry {"a" {:use ["b"]} "b" {:use ["a"]}})]
        (is (thrown? (named-filters/check-uses cyclic)))))))

(deftest any-filter
  (testing "a filter with :any keeps what one of its steps keeps"
    (is (= ["api" "site"] (narrowed-paths [] [(named-filters/step "api-or-web")] nil)))
    (is (= ["db"] (narrowed-paths [] [(named-filters/step "api-or-web" true)] nil))))
  (testing "its steps are ordinary steps, with exclusions and arguments"
    (let [registry (assoc registry
                          "not-db-or-api"
                          (named-filters/any-filter ["!named:db" "named:api"] nil))]
      (is (= ["api" "site"]
             (mapv (fn [entry] (get entry "path"))
                   (named-filters/narrow registry
                                         entries
                                         []
                                         [(named-filters/step "not-db-or-api")]
                                         nil))))))
  (testing "completion shows the steps with or between them"
    (is (= "named:api or web" (get (named-filters/descriptions registry) "api-or-web")))))
