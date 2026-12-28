(ns herd.sample-test
  (:require [clojure.test :refer [deftest is testing]]
            [herd.sample :as sample]))

(deftest parse-and-format
  (testing "a single percentage is the range from 0"
    (is (= [0 10] (sample/parse "10"))))
  (testing "either end of a range can be missing"
    (is (= [60 100] (sample/parse "60:")))
    (is (= [0 9] (sample/parse ":9")))
    (is (= [9 20] (sample/parse "9:20"))))
  (testing "anything but whole percentages and one colon is an error"
    (doseq [text ["0" "101" "many" "20:10" "10:10" "0.5" "1:2:3" ""]]
      (is (thrown? (sample/parse text)) text)))
  (testing "format writes what parse reads"
    (doseq [text ["10" "60:" "9:20"]]
      (is (= text (sample/format-sample (sample/parse text)))))))

(deftest in-sample
  ; These URLs have a CRC-32 at about 0.4 (beta), 8.2 (delta) and 58.1
  ; (alpha) percent of its range.
  (let [beta "https://example.com/beta.git"
        delta "https://example.com/delta.git"
        alpha "https://example.com/alpha.git"]
    (testing "the first PERCENT percent of the range"
      (is (sample/in-sample? beta [0 10]))
      (is (sample/in-sample? delta [0 10]))
      (is (not (sample/in-sample? alpha [0 10]))))
    (testing "a range is half open, so ranges that meet share no URL"
      (is (sample/in-sample? delta [0 9]))
      (is (not (sample/in-sample? delta [9 20])))
      (is (sample/in-sample? alpha [50 100])))))
