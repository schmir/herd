(ns herd.named-filters-test
  (:require [clojure.test :refer [deftest is testing]]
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
