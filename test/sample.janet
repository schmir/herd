# Tests for picking a stable share of the repositories.
(use spork/test)
(import ../src/sample)

(start-suite "sample")

(defn test-crc32-matches-zlib
  "The checksum is the CRC-32 zlib computes, so any tool can say what is picked."
  []
  (assert (= 0xCBF43926 (sample/crc32 "123456789")) "the CRC-32 check value")
  (assert (= 0 (sample/crc32 "")) "the CRC-32 of nothing")
  (assert (= 2946902113 (sample/crc32 "https://example.com/zeta.git"))))

(defn test-parse-reads-a-percentage-or-a-range
  "A single percentage samples from 0, and LOW:HIGH from LOW, as a slice does."
  []
  (assert (deep= [0 10] (sample/parse "10")))
  (assert (deep= [0 100] (sample/parse "100")))
  (assert (deep= [10 20] (sample/parse "10:20")))
  (assert (deep= [0 10] (sample/parse ":10")) "a missing LOW is 0")
  (assert (deep= [90 100] (sample/parse "90:")) "a missing HIGH is 100")
  (assert (deep= [0 100] (sample/parse "0:100")))
  (assert (deep= [0 100] (sample/parse ":")) "a range without ends is everything")
  (each text ["0" "0.5" "0.100" "10.20" "10..20" "1e1" "0x10" "+5" "-5" "101"
              "20:10" "10:10" "1:2:3" "10:101" "many" ""]
    (assert-error (string (describe text) " is not a sample")
                  (sample/parse text))))

(def urls (map |(string "https://example.com/repo-" $ ".git") (range 1000)))

(defn- keep-sample
  "The `urls` in the sample `range`, in their order."
  [range]
  (filter (fn [url] (sample/sampled? url range)) urls))

(defn test-a-sample-keeps-about-its-share
  "A sample keeps about the share it names, in the order given."
  []
  (def kept (keep-sample [0 25]))
  (assert (< 200 (length kept) 300) "about a quarter is kept")
  (assert (deep= kept (filter (fn [url] (index-of url kept)) urls))
          "the order is kept")
  (assert (< 200 (length (keep-sample [50 75])) 300)
          "a range keeps about its width")
  (assert (= 1000 (length (keep-sample [0 100])))
          "100 percent keeps every repository"))

(defn test-samples-nest
  "Whatever a smaller sample picks, a larger one picks too."
  []
  (def small (keep-sample [0 10]))
  (def large (keep-sample [0 20]))
  (assert (< (length small) (length large)))
  (assert (all (fn [url] (index-of url large)) small)
          "the 10 percent sample is part of the 20 percent one"))

(defn test-adjacent-ranges-split-a-sample
  "Ranges that meet share no repository and together make up the range they span."
  []
  (def lower (keep-sample [0 10]))
  (def upper (keep-sample [10 20]))
  (assert (not (some (fn [url] (index-of url upper)) lower))
          "0..10 and 10..20 pick different repositories")
  (assert (= (length (keep-sample [0 20]))
             (+ (length lower) (length upper)))
          "together they pick what 0..20 does"))

(test-crc32-matches-zlib)
(test-parse-reads-a-percentage-or-a-range)
(test-a-sample-keeps-about-its-share)
(test-samples-nest)
(test-adjacent-ranges-split-a-sample)

(end-suite)
