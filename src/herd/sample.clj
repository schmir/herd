; Picking a stable share of the repositories by a checksum of their clone URL.
(ns herd.sample
  (:require [clojure.data.json :as json]
            [herd.util :as u]))

(def- crc-range
  "The number of values a CRC-32 can take."
  0x100000000)

(def- crc-table
  "The CRC-32 table. Made on the first call, so that startup does not pay
  for it."
  (memoize
   (fn []
     (mapv (fn [n]
             (loop [c n
                    k 0]
               (if (= k 8)
                 c
                 (recur (if (odd? c)
                          (bit-xor 0xedb88320 (bit-shift-right c 1))
                          (bit-shift-right c 1))
                        (inc k)))))
           (range 256)))))

(defn- char-of
  "The string of the one character with the code point `cp`. The JSON
  reader makes it, since it reads surrogate pairs."
  [cp]
  (let [hex (fn [n] (str "\\u" (subs (format "%04x" (+ 0x10000 n)) 1)))]
    (json/read-str (str "\""
                        (if (< cp 0x10000)
                          (hex cp)
                          (let [v (- cp 0x10000)]
                            (str (hex (+ 0xd800 (quot v 0x400))) (hex (+ 0xdc00 (mod v 0x400))))))
                        "\""))))

(def- ascii
  "The code point of each ASCII character, by the character. Made on the
  first call, so that startup does not pay for it."
  (memoize (fn [] (into {} (map (fn [cp] [(char-of cp) cp])) (range 128)))))

(defn- code-point
  "The code point of the character `c`, found by comparing it with others,
  since the language has no function that gives it."
  [c]
  (or (get (ascii) c)
      (loop [low 0x80
             high 0x10ffff]
        (let [mid (quot (+ low high) 2)
              ; The surrogates are not characters.
              mid (if (and (>= mid 0xd800) (< mid 0xe000)) 0xe000 mid)
              probe (char-of mid)
              order (compare c probe)]
          (cond
            (zero? order)
              mid
            (>= low high)
              mid
            (neg? order)
              (recur low (dec mid))
            :else
              (recur (inc mid) high))))))

(defn- utf8-bytes
  "The UTF-8 bytes of `text`."
  [text]
  (mapcat (fn [c]
            (let [cp (code-point c)]
              (cond
                (< cp 0x80)
                  [cp]
                (< cp 0x800)
                  [(bit-or 0xc0 (bit-shift-right cp 6))
                   (bit-or 0x80 (bit-and cp 0x3f))]
                (< cp 0x10000)
                  [(bit-or 0xe0 (bit-shift-right cp 12))
                   (bit-or 0x80 (bit-and (bit-shift-right cp 6) 0x3f))
                   (bit-or 0x80 (bit-and cp 0x3f))]
                :else
                  [(bit-or 0xf0 (bit-shift-right cp 18))
                   (bit-or 0x80 (bit-and (bit-shift-right cp 12) 0x3f))
                   (bit-or 0x80 (bit-and (bit-shift-right cp 6) 0x3f))
                   (bit-or 0x80 (bit-and cp 0x3f))])))
   text))

(defn crc32
  "The CRC-32 of `text`, as zlib computes it."
  [text]
  (bit-xor 0xffffffff
           (let [table (crc-table)]
             (reduce (fn [c b]
                       (bit-xor (table (bit-and (bit-xor c b) 0xff))
                                (bit-shift-right c 8)))
                     0xffffffff
                     (utf8-bytes text)))))

(defn- bound
  "The percentage `text` writes, `missing` when it is empty, or nil when it
  is anything but digits."
  [text missing]
  (cond
    (empty? text)
      missing
    (re-matches #"\d+" text)
      (parse-long text)))

(defn parse
  "The sample that `text` names as [low high] percentages, or raise. A single
  PERCENT is 0:PERCENT. LOW:HIGH is the half-open range from LOW up to HIGH."
  [text]
  (let [parts (string/split text ":" -1)
        [low high] (case (count parts)
                     1 [0 (bound (parts 0) nil)]
                     2 [(bound (parts 0) 0) (bound (parts 1) 100)]
                     [nil nil])]
    (when-not (and low high (<= 0 low) (< low high) (<= high 100))
      (u/fail "expected a whole percentage from 1 to 100, "
              "or LOW:HIGH with 0 <= LOW < HIGH <= 100"))
    [low high]))

(defn format-sample
  "Write the sample [low high] the way parse reads it, as briefly as it can be."
  [[low high]]
  (cond
    (zero? low)
      (str high)
    (= 100 high)
      (str low ":")
    :else
      (str low ":" high)))

(defn sampled?
  "Whether the CRC-32 of the clone URL of the repository lies from `low`
  percent up to, but not including, `high` percent of the values a CRC-32
  can take."
  [repository [low high]]
  (let [checksum (crc32 (:clone-url repository))]
    (and (<= (* low 0.01 crc-range) checksum)
         (< checksum (* high 0.01 crc-range)))))

(defn keep-sample
  "Keep the `repositories` in the sample [low high], in their order."
  [repositories sample]
  (filterv (fn [repository] (sampled? repository sample)) repositories))
