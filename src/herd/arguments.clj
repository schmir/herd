; Parsing the herd command line with babashka.cli.
(ns herd.arguments
  (:require [babashka.cli :as cli]
            [herd.util :as u]))

(defn spec
  "The babashka.cli spec of the declared `options`, with the defaults from
  `defaults`, a map of name to value. The values of each option that
  accumulates are [n value] pairs. All of them share one counter n, so the
  order of -f and -x given together is kept."
  [options defaults]
  (let [counter (atom 0)
        tag (fn [acc value] (conj (or acc []) [(swap! counter inc) value]))]
    (mapv (fn [option]
            (let [default (get defaults (:name option))]
              [(keyword (:name option))
               (cond-> {:desc (:help option)}
                 (:short option) (assoc :alias (keyword (:short option)))
                 (:value-name option) (assoc :ref (:value-name option))
                 (some? default) (assoc :default default)
                 (and (some? default) (:default-desc option)) (assoc :default-desc
                                                                     (:default-desc option))
                 true (merge (case (:kind option)
                               :flag {:coerce :boolean}
                               :option {:coerce :string}
                               :accumulate {:coerce [:string] :collect tag})))]))
          options)))

(defn parse
  "Parse `args`, which do not hold the program name, against `spec`. Return
  {:opts {...} :args [...]}. With `positional?` the arguments after the
  options are returned. Without it, an argument that is not an option is an
  error. On an error, throw ex-info with the message."
  [args spec positional?]
  (let [parsed (cli/parse-args args
                               {:spec spec
                                :restrict true
                                :repeated-opts true
                                :restrict-args (not positional?)})]
    {:opts (:opts parsed) :args (vec (or (:args parsed) []))}))

(defn tagged-in-order
  "The [name value] pairs of the accumulated options `names` in `opts`, in
  the order they were given."
  [opts names]
  (map (fn [[_ name value]] [name value])
       (sort-by first
                (mapcat (fn [name] (map (fn [[n value]] [n name value]) (get opts name)))
                 names))))

(defn help-text
  "The help text of a command: the `usage` line, the `description`, the
  options of `spec`, and the `footer` unless that is nil."
  [usage description spec footer]
  (str "Usage: "
       usage
       "\n\n"
       description
       "\n\n"
       "Options:\n" (cli/format-opts {:spec spec})
       "\n"
       (if footer (str "\n" footer "\n") "")))

(defn version-requested?
  "Whether `args` asks for the version. Only the very first argument can."
  [args]
  (let [arg (get args 1)]
    (cond
      (nil? arg)
        false
      (u/starts? arg "--")
        (= "--version" arg)
      (and (u/starts? arg "-") (> (count arg) 1))
        (every? (fn [c] (= c "V")) (subs arg 1))
      :else
        false)))
