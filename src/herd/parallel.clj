; Running an operation on each repository in parallel, with progress.
(ns herd.parallel
  (:require [clojure.string :as string]
            [clozy.signal :as signal]
            [herd.process :as process]
            [herd.util :as u]))

(def default-jobs
  "Number of repository operations allowed to run at the same time."
  6)

(def spinner-frames
  "Frames cycled through beside each active repository."
  ["⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏"])

(defn terminal-width
  "Usable columns of the terminal on the descriptor `fd`, 1 unless given,
  or 80 when the size is unknown."
  ([] (terminal-width 1))
  ([fd]
   (let [columns (os/columns fd)]
     (if (and columns (< 20 columns 1000)) columns 80))))

(def max-jobs
  "The largest usable job count."
  0x7fffffff)

(defn jobs?
  "Whether `job-count` is a usable number of operations to run at the same
  time."
  [job-count]
  (and (pos-int? job-count) (<= job-count max-jobs)))

(defn- require-jobs [jobs]
  (when-not (jobs? jobs)
    (u/fail "jobs must be a positive integer"))
  jobs)

(def interrupt-exit-code
  "Status of a run interrupted from the terminal: 128 plus SIGINT."
  130)

(defn write-to
  "Write `text` to `stream`: :stdout, :stderr, or an atom that collects the
  text. A stream is flushed, so that it keeps its place among the others."
  [stream text]
  (cond
    (= :stdout stream)
      (do (print text) (flush))
    (= :stderr stream)
      (do (eprint text) (flush))
    :else
      (swap! stream str text)))

(defn make-progress
  "Create the state for one parallel repository run."
  [total outcomes jobs live?]
  (require-jobs jobs)
  (atom {:total total
         :jobs jobs
         :outcomes outcomes
         :counts (into {} (map (fn [[key]] [key 0])) outcomes)
         ; Each busy worker slot: the repository path and when it began.
         :active {}
         :frame 0
         :drawn 0
         :running? true
         :interrupted? false
         :live? live?}))

(defn- erase
  "Remove the drawn block, leaving the cursor where it began."
  [progress]
  (when (pos? (:drawn @progress))
    (write-to :stderr (str "\u001b[" (:drawn @progress) "A\u001b[J"))
    (swap! progress assoc :drawn 0)))

(defn fit-path
  "Trim a path from the left while keeping its distinguishing tail."
  [path width]
  (let [segments (string/split path "/" -1)
        text (loop [text path
                    index 0]
               (if (and (> (string/display-width text) width)
                        (< (inc index) (count segments)))
                 (recur (str "…/" (string/join "/" (drop (inc index) segments))) (inc index))
                 text))]
    (if (> (string/display-width text) width)
      (string/slice-width text width)
      text)))

(defn- tally
  "The number of repositories with an outcome so far, and what each outcome
  counted, in the order the outcomes were declared."
  [state]
  (let [counted (map (fn [[key label]] [(get (:counts state) key) label]) (:outcomes state))]
    [(transduce (map first) + 0 counted)
     (string/join ", " (map (fn [[n label]] (str n " " label)) counted))]))

(defn format-elapsed
  "A running time of `seconds` as a short label: 42s, 3m07s or 2h05m."
  [seconds]
  (let [whole (max 0 (quot (long seconds) 1))
        minutes (quot whole 60)]
    (cond
      (< whole 60)
        (format "%ds" whole)
      (< whole 3600)
        (format "%dm%02ds" minutes (mod whole 60))
      :else
        (format "%dh%02dm" (quot minutes 60) (mod minutes 60)))))

(def elapsed-width
  "Columns of the field that the running time is right-aligned in."
  6)

(def quiet-seconds
  "How long a repository runs before its row shows the time."
  5)

(defn progress-lines
  "The lines for the active repositories, each with how long it has run at
  `now`, in milliseconds, and the tally."
  [state width now]
  (let [frame (spinner-frames (mod (:frame state) (count spinner-frames)))
        rows (keep (fn [slot]
                     (when-let [{path :path started :started} (get (:active state) slot)]
                       (let [seconds (/ (- now started) 1000)
                             label (if (<= seconds quiet-seconds) "" (format-elapsed seconds))
                             padding (max 0 (- elapsed-width (count label)))
                             elapsed (str (u/repeat-str " " padding) label " ")]
                         (str frame " " elapsed (fit-path path (- width 2 (count elapsed)))))))
                   (range (:jobs state)))
        [completed counted] (tally state)]
    (concat rows
            [(string/slice-width (str completed "/" (:total state) "  " counted) width)])))

(defn- draw
  "Repaint the live block when stderr is a terminal, in one write."
  [progress]
  (when (:live? @progress)
    ; Leave one column unused so a line cannot wrap.
    (let [width (dec (terminal-width 2))
          state @progress
          lines (progress-lines state width (os/clock))
          frame (str (if (pos? (:drawn state)) (str "\u001b[" (:drawn state) "A") "")
                     (string/join (map (fn [line] (str line "\u001b[K\n")) lines))
                     "\u001b[J")]
      (swap! progress assoc :drawn (count lines))
      (write-to :stderr frame))))

(defn- report
  "Write one message to `stream` above the live block, then redraw it."
  [progress stream & parts]
  (erase progress)
  (write-to stream (str (apply str parts) "\n"))
  (draw progress))

(defn- animate
  "Cycle the spinner until the run finishes."
  [progress]
  (when (:live? @progress)
    (spawn (fn []
             (loop []
               (sleep 80)
               (when (:running? @progress)
                 (swap! progress update :frame inc)
                 (draw progress)
                 (recur)))))))

(defn- watch-for-interrupt
  "Take over SIGINT for the run, so an interrupt winds the run down: the
  first stops it claiming repositories, and a second, or one once the run is
  over, exits. SIGTERM and SIGHUP end the run at once, and are passed on to
  each command, which has a session of its own."
  [progress]
  (doseq [[sig number] [[:term 15] [:hup 1]]]
    (signal/on-signal sig
                      (fn []
                        (erase progress)
                        (process/interrupt-all number)
                        (exit (+ 128 number)))))
  (signal/on-signal :int
                    (fn []
                      (when (or (:interrupted? @progress) (not (:running? @progress)))
                        (erase progress)
                        (process/interrupt-all)
                        (exit interrupt-exit-code))
                      (swap! progress assoc :interrupted? true))))

(defn for-each-repository
  "Run `operation` for each repository with at most `jobs` active at a time.
  `outcomes` lists the [key label] pairs that a repository can end in. The
  operation gets the repository and a reporter, and returns an outcome key.
  Errors and unknown outcomes count as :failed. The live progress block is
  drawn when stderr is a terminal and `live?` is not false. `stop?`, when
  given, is asked before each repository is claimed. What the operation
  reports goes to `output`, :stderr unless given.

  Return {:counts :interrupted? :stopped? :summary}."
  [repositories outcomes operation {:keys [jobs live? stop? output]}]
  (when-not (some (fn [[key]] (= :failed key)) outcomes)
    (u/fail "repository outcomes must include :failed"))
  (let [repositories (vec repositories)
        output (or output :stderr)
        total (count repositories)
        jobs (require-jobs (or jobs default-jobs))
        live? (if (nil? live?) (os/tty? 2) live?)
        ; More workers than repositories would only draw empty rows.
        workers (max 1 (min jobs total))
        progress (make-progress total outcomes workers live?)
        cursor (atom 0)
        stopping? (fn [] (or (:interrupted? @progress) (and stop? (stop?))))
        worker (fn [slot]
                 (loop []
                   ; An interrupted run finishes what is in flight and claims
                   ; nothing more.
                   (when (and (not (stopping?)) (< @cursor total))
                     ; Claiming an index does not yield, so two workers
                     ; cannot claim it.
                     (let [index @cursor
                           _ (reset! cursor (inc index))
                           repository (repositories index)]
                       (swap! progress assoc-in
                         [:active slot]
                         {:path (:path repository) :started (os/clock)})
                       (draw progress)
                       (let [outcome
                             (try
                               (operation repository
                                          (fn [& parts] (apply report progress output parts)))
                               (catch e
                                 (report progress :stderr (:path repository) ": " (u/message e))
                                 :failed))
                             outcome (if (contains? (:counts @progress) outcome)
                                       outcome
                                       (do (report progress
                                                   :stderr (:path repository)
                                                   ": operation returned unknown outcome " outcome)
                                           :failed))]
                         (swap! progress (fn [state]
                                           (-> state
                                               (update :active dissoc slot)
                                               (update-in [:counts outcome] inc))))
                         (draw progress)
                         (recur))))))]
    (watch-for-interrupt progress)
    (animate progress)
    (try
      (let [done (doall (map (fn [slot] (spawn (fn [] (worker slot)))) (range workers)))]
        (doseq [ch done] (take! ch)))
      (finally
       (swap! progress assoc :running? false)
       (erase progress)))
    (let [state @progress
          reached (reduce + 0 (vals (:counts state)))
          stopped? (and (not (:interrupted? state)) (< reached total))]
      (when (:interrupted? state)
        (u/errln "Interrupted after " reached " of " total " repositories"))
      {:counts (:counts state)
       :interrupted? (:interrupted? state)
       :stopped? stopped?
       :summary (second (tally state))})))
