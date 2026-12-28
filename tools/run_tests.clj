#!/usr/bin/env -S clozy -I src -I test
; Run the unit tests: every *_test.clj file below test/. Exit 1 when a test
; fails or raises an error. Run it from the repository root as
;   tools/run_tests.clj [-v]
; With -v, it lists each test file and the tests that the file defines.
(ns run-tests
  (:require [babashka.cli :as cli]
            [babashka.fs :as fs]
            [clojure.string :as string]
            [clojure.test :as t]
            [herd.util :as u]))

(defn- test-files
  "The sorted paths below `directory` of the files that end in _test.clj."
  [directory]
  (mapcat (fn [name]
            (let [path (str (fs/path directory name))]
              (cond
                (fs/directory? path)
                  (test-files path)
                (u/ends? name "_test.clj")
                  [path]
                :else
                  [])))
   (sort (os/list-dir directory))))

(def spec
  {:verbose {:alias :v :coerce :boolean :desc "List the tests of each file"}})

(def verbose?
  (try (:verbose (:opts (cli/parse-args (command-line-args) {:spec spec :restrict true})))
       (catch e
         (u/errln (ex-message e))
         (u/errln (cli/format-opts {:spec spec}))
         (exit 2))))

(doseq [path (test-files "test")]
  (let [defined (load-file path)]
    (when verbose?
      (println path)
      (doseq [name (sort (map str (keys defined)))]
        (println "  " name)))))

(let [result (t/run-all-tests)]
  (flush)
  (exit (if (zero? (+ (:fail result) (:error result))) 0 1)))
