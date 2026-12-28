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
         {"web" {:value (fn [entry] (= "web" (get entry "group")))}
          "named" {:value (fn [entry name] (= name (get entry "path")))}
          "boom" {:value (fn [entry] (throw (ex-info "boom" {})))}
          "api-and-web" {:use ["named:api" "web"]}}))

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
