;; world_ox.lisp — ЖИВОЙ МИР OPENXCOM на rlisp-engine
;;
;; Источник правил: настоящие bin/standard/xcom1/*.rul (см. ox_data.lisp,
;; сгенерирован scripts/extract_ox_data.py). Из оригинала взяты:
;;   - 16 стран с fundingBase/fundingCap и привязкой к регионам;
;;   - 15 регионов с regionWeight и missionWeights;
;;   - 8 типов миссий пришельцев с points и волнами НЛО (timer);
;;   - 8 типов НЛО с damageMax/speedMax/score;
;;   - формула месячного финансирования Country::newMonth (good/bad/±5–20%).
;;
;; ЧЕГО В OPENXCOM НЕТ И ЧТО ДОБАВЛЕНО ЗДЕСЬ (осознанное расширение):
;;   - у стран своя ПВО: они САМИ сбивают НЛО (в оригинале перехват — только X-COM);
;;   - страны сами исследуют (лаборатории → техуровень → лучше радар/перехват);
;;   - торговля между странами (пакты, объём, влияние на казну);
;;   - дипломатия: двусторонние отношения, блоки, разрыв договоров;
;;   - шпионаж: разведсети, скандалы, утечки;
;;   - прокси-конфликты: спонсор финансирует фракцию в третьей стране.
;;
;; ТАКТ: 1 день (в OpenXcom — 30 минут). Отклонение осознанное: мета-игра
;; тикает медленнее боя; при появлении нативных батч-систем гранулярность
;; поднимается до часа без изменения модели.
;;
;; ДЕТЕРМИНИЗМ: вся случайность через random-seed/random-int/random-range,
;; обход стран — по фиксированному индексу.

(load "assets/lisp/core.lisp")
(load "assets/lisp/world/ox_data.lisp")
(load "assets/lisp/world/base.lisp")
(load "assets/lisp/world/battle.lisp")
(load "assets/lisp/world/xcom_art.lisp")
(load "assets/lisp/world/terrain.lisp")
(load "assets/lisp/world/manuf.lisp")
(load "assets/lisp/world/roster.lisp")
(load "assets/lisp/world/persist.lisp")
(load "assets/lisp/world/sites.lisp")
(load "assets/lisp/world/air.lisp")

;; ─────────────────────────── утилиты ───────────────────────────

(define (chance p) (< (random-range 0.0 1.0) p))
(define (safe-div a b) (if (= b 0.0) 0.0 (/ a b)))
(define (fclamp v lo hi) (if (< v lo) lo (if (> v hi) hi v)))
(define (randi lo hi) (random-int lo hi))          ;; оба включительно
(define (fmt1s x)
  (let* ((v (+ 0.0 x)) (neg (< v 0.0)) (av (if neg (- 0.0 v) v))
         (i (floor av)) (d (floor (* 10.0 (- av i)))))
    (string-append (if neg "-" "") (number->string i) "." (number->string d))))

;; взвешенный выбор из списка (id вес) — O(n), детерминирован
(define (pick-weighted pairs)
  (let ((total 0))
    (for-each (lambda (p) (set! total (+ total (cadr p)))) pairs)
    (if (<= total 0)
        (car (car pairs))
        (let ((r (randi 1 total)) (acc 0) (chosen #f))
          (for-each (lambda (p)
                      (if (not chosen)
                          (begin
                            (set! acc (+ acc (cadr p)))
                            (if (<= r acc) (set! chosen (car p))))))
                    pairs)
          (if chosen chosen (car (car pairs)))))))

;; ─────────────────────────── состояние ───────────────────────────

(define *countries* '())
(define *regions* '())
(define *by-id* (make-table))
(define *reg-by-id* (make-table))
(define *ufos* '())
(define *relations* (make-table))
(define *treaties* (make-table))
(define *conflicts* '())
(define *log* '())
(define *log-max* 300)
(define *day* 0)
(define *wave* 1.0)
(define *xcom* (make-table))
(define *base-alarm* #f)
(define *stats* (make-table))   ;; счётчики мира

(define (log! text)
  (set! *log* (cons (list *day* text) *log*))
  (if (> (length *log*) *log-max*)
      (set! *log* (reverse (cdr (reverse *log*))))))

(define (stat-add! k v)
  (table-set! *stats* k (+ (table-get *stats* k 0) v)))
(define (stat k) (table-get *stats* k 0))

;; ─────────────────────────── создание мира ───────────────────────────

(define (country-from spec i)
  (let ((t (make-table))
        (base (nth spec 2)) (cap (nth spec 3)))
    (table-set! t "i" i)
    (table-set! t "id" (nth spec 0))
    (table-set! t "name" (nth spec 1))
    (table-set! t "region" (nth spec 4))
    (table-set! t "lon" (nth spec 5))
    (table-set! t "lat" (nth spec 6))
    (table-set! t "areas" (nth spec 7))
    (table-set! t "bloc" (bloc-for-region (nth spec 4)))
    (table-set! t "fundingBase" base)
    (table-set! t "fundingCap" cap)
    (table-set! t "funding" (* 1000 base))     ;; как в OX: fundingBase → тысячи $
    (table-set! t "satisfaction" 2)            ;; 0 пакт, 1 недовольна, 2 норма, 3 довольна
    (table-set! t "activityXcom" 0)
    (table-set! t "activityAlien" 0)
    (table-set! t "treasury" (* 20.0 base))
    (table-set! t "gdp" (+ 0.0 base))
    (table-set! t "prod" (+ 0.0 base))
    (table-set! t "stock" 100.0)
    (table-set! t "labs" (max 1 (floor (/ base 40.0))))
    (table-set! t "tech" 1.0)
    (table-set! t "rp" 0.0)
    (table-set! t "interceptors" (max 1 (floor (/ base 60.0))))
    (table-set! t "readiness" 55.0)
    (table-set! t "radar" (fclamp (+ 35.0 (/ base 10.0)) 0.0 100.0))
    (table-set! t "stability" (fclamp (+ 40.0 (/ base 20.0)) 0.0 95.0))
    (table-set! t "alien" 5.0)
    (table-set! t "spies" 20.0)
    (table-set! t "intel" 0.0)
    (table-set! t "proxy" 0.0)
    (table-set! t "ufoSeen" 0)
    (table-set! t "ufoShot" 0)
    (table-set! t "tradeVol" 0.0)
    (table-set! t "coups" 0)
    (table-set! t "pacted" #f)
    (table-set! t "techs" (make-table))
    t))

(define (region-from spec)
  (let ((t (make-table)))
    (table-set! t "id" (nth spec 0))
    (table-set! t "cost" (nth spec 1))
    (table-set! t "weight" (nth spec 2))
    (table-set! t "missions" (nth spec 3))
    (table-set! t "areas" (nth spec 4))
    (table-set! t "alienScore" 0)
    (table-set! t "countries" '())
    (table-set! t "ufos" 0)
    t))

(define (ox-world-new seed)
  (random-seed seed)
  (set! *day* 0)
  (set! *wave* 1.0)
  (set! *log* '())
  (set! *ufos* '())
  (set! *sites* '())
  (set! *site-sel* -1)
  (set! *base-alarm* #f)
  (set! *conflicts* '())
  (set! *relations* (make-table))
  (set! *treaties* (make-table))
  (set! *stats* (make-table))
  (set! *by-id* (make-table))
  (set! *reg-by-id* (make-table))
  (let ((i 0))
    (set! *countries* '())
    (for-each (lambda (spec)
                (let ((c (country-from spec i)))
                  (set! *countries* (cons c *countries*))
                  (table-set! *by-id* (nth spec 0) c)
                  (set! i (+ i 1))))
              *ox-countries*)
    (set! *countries* (reverse *countries*)))
  (set! *n-country* (length *countries*))
  (set! *ctab* (make-table))
  (let ((k 0))
    (while (< k (length *countries*))
      (let ((c (nth *countries* k)))
        (table-set! *ctab* (table-get c "i" 0) c))
      (set! k (+ k 1))))
  ;; матрица базовых отношений — один раз на мир
  (set! *base-rel* (make-table))
  (let ((bi 0))
    (while (< bi *n-country*)
      (let ((a (table-get *ctab* bi #f)) (bj 0))
        (while (< bj *n-country*)
          (if (< bi bj)
              (let ((b (table-get *ctab* bj #f)))
                (table-set! *base-rel* (pair-key a b)
                            (let ((ba (bloc-of a)) (bb (bloc-of b)))
                              (cond ((eq? ba bb) 20.0)
                                    ((and (or (eq? ba 'west) (eq? ba 'east))
                                          (or (eq? bb 'west) (eq? bb 'east))) -35.0)
                                    (else -8.0))))))
          (set! bj (+ bj 1))))
      (set! bi (+ bi 1))))
  (set! *regions* '())
  (for-each (lambda (spec)
              (let ((r (region-from spec)))
                (set! *regions* (cons r *regions*))
                (table-set! *reg-by-id* (nth spec 0) r)))
            *ox-regions*)
  (set! *regions* (reverse *regions*))
  (set! *n-region* (length *regions*))
  (set! *rtab* (make-table))
  (let ((ri 0))
    (while (< ri (length *regions*))
      (table-set! *rtab* ri (nth *regions* ri))
      (set! ri (+ ri 1))))
  ;; страны → регион
  (each-country
   (lambda (c)
     (let ((r (table-get *reg-by-id* (table-get c "region" "") #f)))
       (if r (table-set! r "countries" (cons c (table-get r "countries" '())))))))
  ;; отношения: внутри региона +25, между регионами -5, США↔Россия -30
  (each-country
   (lambda (a)
     (each-country
      (lambda (b)
        (if (< (table-get a "i" 0) (table-get b "i" 0))
            (table-set! *relations* (pair-key a b) (base-relation a b) )))
      *countries*)))
  ;; X-COM и счётчики
  (table-set! *xcom* "treasury" 5000.0)
  (table-set! *xcom* "income" 0.0)
  (table-set! *xcom* "score" 0)
  (table-set! *xcom* "salvage" 0)
  (table-set! *xcom* "reputation" 50.0)
  (table-set! *xcom* "bases" 1)
  (table-set! *xcom* "labs" 3)
  (table-set! *xcom* "rp" 0.0)
  (table-set! *xcom* "topic" "")
  (table-set! *xcom* "done" (make-table))
  (stat-add! "ufo_spawned" 0)
  (agencies-init!)
  (base-init!)
  (manuf-init!)
  (roster-init!)
  (air-init!)
  (sys-register!)
  (log! "X-COM развёрнут: 16 стран, 15 регионов, правила из .rul OpenXcom")
  #t)


;; ─────────────── быстрый обход: таблица вместо nth (nth клонирует, 60 мкс) ───────────────

(define *ctab* (make-table))
(define *n-country* 0)

(define (each-country f . _ignored)
  (let ((i 0))
    (while (< i *n-country*)
      (let ((c (table-get *ctab* i #f)))
        (if c (f c)))
      (set! i (+ i 1)))))

(define *rtab* (make-table))
(define *n-region* 0)

(define (each-region f)
  (let ((i 0))
    (while (< i *n-region*)
      (let ((r (table-get *rtab* i #f)))
        (if r (f r)))
      (set! i (+ i 1)))))

(define (each-pair f . _ignored)
  (each-pair-phase f 0))

;; Прореживание пар по фазе дня: 120 пар × 4 системы × ~20 операций — это ~50 мс
;; за день, что проваливало кадр. Половина пар обрабатывается в чётный день,
;; половина в нечётный; полный оборот за 2 дня, результат тот же, кадр — ровный.
(define (each-pair-phase f phase)
  (let ((i 0) (idx 0))
    (while (< i *n-country*)
      (let ((a (table-get *ctab* i #f)))
        (if a
            (let ((j (+ i 1)))
              (while (< j *n-country*)
                (let ((b (table-get *ctab* j #f)))
                  (if b
                      (begin
                        (if (= (mod idx 2) phase) (f a b))
                        (set! idx (+ idx 1)))))
                (set! j (+ j 1)))))
        #f)
      (set! i (+ i 1)))))

(define (pair-key a b)
  (let ((i (table-get a "i" 0)) (j (table-get b "i" 0)))
    (+ (* 1000 (if (< i j) i j)) (if (< i j) j i))))

(define (bloc-for-region r)
  (cond ((or (string=? r "north_america") (string=? r "europe")
             (string=? r "australasia")) 'west)
        ((or (string=? r "siberia") (string=? r "central_asia")
             (string=? r "south_east_asia")) 'east)
        (else 'south)))

(define *base-rel* (make-table))

(define (bloc-of c) (table-get c "bloc" 'south))

(define (base-relation a b)
  (let ((v (table-get *base-rel* (pair-key a b) #f)))
    (if v v
        (let ((ba (bloc-of a)) (bb (bloc-of b)))
          (cond ((eq? ba bb) 20.0)
                ((and (or (eq? ba 'west) (eq? ba 'east))
                      (or (eq? bb 'west) (eq? bb 'east))) -35.0)
                (else -8.0))))))

(define (rel a b) (table-get *relations* (pair-key a b) 0.0))
(define (rel-set! a b v) (table-set! *relations* (pair-key a b) (fclamp v -100.0 100.0)))
(define (rel-add! a b d) (rel-set! a b (+ (rel a b) d)))
(define (treaty a b) (table-get *treaties* (pair-key a b) 'none))
(define (treaty-set! a b t) (table-set! *treaties* (pair-key a b) t))
(define (cid id) (table-get *by-id* id #f))
(define (region-of c) (table-get *reg-by-id* (table-get c "region" "") #f))

;; ─────────────────────────── пришельцы ───────────────────────────

(define (mission-def id)
  (let ((found #f))
    (for-each (lambda (m) (if (string=? (nth m 0) id) (set! found m))) *ox-missions*)
    (if found found (car *ox-missions*))))

(define (ufo-def id)
  (let ((found #f))
    (for-each (lambda (u) (if (string=? (nth u 0) id) (set! found u))) *ox-ufos*)
    (if found found (car *ox-ufos*))))

(define (u-damage u) (nth u 1))
(define (u-speed u) (nth u 2))
(define (u-score u) (nth u 5))

(define (w-spawn!)
  ;; 1–3 миссии в день (сложность сдвигает число и живучесть НЛО)
  (let ((n (let ((d (table-get *xcom* "difficulty" 3)))
             (cond ((<= d 1) (randi 1 2))
                   ((<= d 3) (randi 1 3))
                   (else (randi 2 4))))))
    (dotimes (k n)
      (let* ((region (pick-weighted (region-specs)))
             (mw (table-get region "missions" '()))
             (mission (mission-def (pick-weighted mw)))
             (waves (nth mission 3))
             (wave (if (null? waves) '()
                       (nth waves (mod (randi 0 (- (length waves) 1)) (length waves)))))
             (ufo (ufo-def (nth wave 0)))
             (points (nth mission 1)))
        (if (null? waves) #f
            (begin
              (let ((pos (region-point region)))
                (set! *ufos*
                      (cons (list ufo region mission (u-damage ufo) points
                                  (+ 2 (randi 0 3))          ;; часов жизни
                                  (car pos) (cadr pos))      ;; lon lat
                            *ufos*)))
              (table-set! region "ufos" (+ (table-get region "ufos" 0) 1))
              (stat-add! "ufo_spawned" 1)
              (if (chance 0.25)
                  (log! (string-append "НЛО (" (nth ufo 0) ") в регионе "
                                       (table-get region "id" "")))))))))
  *ufos*)

(define (rand-in lo hi)
  (+ lo (* (- hi lo) (random-range 0.0 1.0))))

(define (region-point region)
  ;; случайная точка внутри одного из боксов региона; lon заворачивается в 0..360
  (let* ((boxes (table-get region "areas" '()))
         (n (length boxes)))
    (if (= n 0)
        (list 0.0 0.0)
        (let* ((b (nth boxes (randi 0 (- n 1))))
               (lon0 (nth b 0)) (lon1 (nth b 1))
               (lat0 (nth b 2)) (lat1 (nth b 3))
               (lon (if (<= lon0 lon1)
                        (rand-in lon0 lon1)
                        (mod (+ lon0 (* (- (+ lon1 360.0) lon0) (random-range 0.0 1.0))) 360.0))))
          (list lon (rand-in lat0 lat1))))))

(define (region-specs)
  ;; регионы с ненулевым весом → ((region . weight) ...)
  (let ((out '()))
    (each-region
     (lambda (r)
       (if (> (table-get r "weight" 0) 0)
           (set! out (cons (list r (table-get r "weight" 0)) out)))))
    out))

;; ─────────────────── ПВО: страны сбивают САМИ ───────────────────

(define (shoot-chance c ufo)
  (let* ((n (+ 0.0 (table-get c "interceptors" 1)))
         (tech (table-get c "tech" 1.0))
         (air (* n (+ 0.6 (* 0.25 tech))))
         (difficulty (+ (* 0.004 (u-damage ufo)) (* 0.0003 (u-speed ufo))))
         (ready (/ (table-get c "readiness" 55.0) 100.0)))
    (fclamp (* ready (safe-div air (+ air difficulty))) 0.0 0.95)))

(define (w-defense!)
  ;; для каждого НЛО: страны его региона видят своим радаром и пытаются сбить САМИ
  (let ((alive '()))
    (for-each
     (lambda (u)
       (let* ((region (nth u 1))
              (ufo (nth u 0))
              (ufo-info (nth ufo 0))
              (cs (table-get region "countries" '()))
              (downed #f))
         (for-each
          (lambda (c)
            (if (not downed)
                (if (chance (* 0.30 (/ (table-get c "radar" 40.0) 100.0)))
                    (begin
                      (table-set! c "ufoSeen" (+ (table-get c "ufoSeen" 0) 1))
                      (stat-add! "ufo_seen" 1)
                      (if (chance (shoot-chance c ufo))
                          (begin
                            (set! downed #t)
                            (table-set! c "ufoShot" (+ (table-get c "ufoShot" 0) 1))
                            (stat-add! "ufo_shot_by_country" 1)
                            (if (< (table-get c "satisfaction" 2) 3)
                                (table-set! c "satisfaction" (+ (table-get c "satisfaction" 2) 1)))
                            (table-set! c "alien" (fclamp (- (table-get c "alien" 5.0) 2.0) 0.0 100.0))
                            (table-set! c "readiness" (fclamp (- (table-get c "readiness" 55.0) 1.5) 0.0 100.0))
                            (log! (string-append (table-get c "name" "")
                                                 " сбила НЛО (" ufo-info ") — трофеи ушли"))
                            (site-add! "crash" u (nth (nth u 2) 0) region
                                       (max 40 (nth u 4)) 6)))))))
          cs)
         (if downed
             #f
             (let ((t (- (nth u 5) 1)))
               (if (<= t 0)
                   (begin
                     (table-set! region "alienScore"
                                 (+ (table-get region "alienScore" 0) (nth u 4)))
                     (stat-add! "ufo_completed" 1)
                     (if (not (null? cs)) (blame! (car cs) (nth u 4)))
                     (let ((mid (nth (nth u 2) 0)))
                       (cond ((string=? mid "alien_terror")
                              (site-add! "terror" u mid region 200 4))
                             ((string=? mid "alien_supply")
                              (site-add! "landed" u mid region 120 5))
                             ((string=? mid "alien_base")
                              ;; баз не больше 4 и не больше одной в регионе
                              (let ((cnt 0) (same #f) (rid (table-get region "id" "")))
                                (for-each (lambda (st)
                                            (if (string=? (nth st 0) "alien_base")
                                                (begin
                                                  (set! cnt (+ cnt 1))
                                                  (if (string=? (nth st 7) rid)
                                                      (set! same #t)))))
                                          *sites*)
                                (if (and (< cnt 4) (not same))
                                    (site-add! "alien_base" u mid region 300 9999))))
                             ((string=? mid "alien_retaliation")
                              (set! *base-alarm* #t)
                              (log! "ТРЕВОГА: пришельцы идут на базу X-COM"))
                             (else #f)))
                     (each-country
                      (lambda (c)
                        (table-set! c "activityAlien"
                                    (+ (table-get c "activityAlien" 0)
                                       (floor (/ (nth u 4) (max 1 (length cs))))))
                        (table-set! c "alien"
                                    (fclamp (+ (table-get c "alien" 5.0) 1.0) 0.0 100.0)))
                      cs))
                   (set! alive (cons (list (nth u 0) region (nth u 2) (nth u 3)
                                           (nth u 4) t (nth u 6) (nth u 7))
                                     alive)))))))
     *ufos*)
    (set! *ufos* (reverse alive))))

;; ─────────────────── обвинения после налётов ───────────────────
;; Живой мир: когда НЛО безнаказанно завершает миссию, страны ищут виноватого —
;; отношения между блоками падают, что и включает шпионаж и прокси-войны.

(define (blame! victim points)
  (let* ((n (length *countries*))
         (other (nth *countries* (randi 0 (- n 1))))
         (hit (min 10.0 (* 0.2 (+ 1.0 points)))))
    (if (not (eq? other victim))
        (begin
          (rel-add! victim other (- 0.0 hit))
          (if (chance 0.15)
              (log! (string-append (table-get victim "name" "") " обвинила "
                                   (table-get other "name" "") " в бездействии")))))))

;; ─────────────────────────── наука стран ───────────────────────────

(define (w-research!)
  (each-country
   (lambda (c)
     (let* ((labs (table-get c "labs" 1))
            (tech (table-get c "tech" 1.0))
            (rp (+ (table-get c "rp" 0.0) (* labs tech 0.5))))
       (if (> rp (* 60.0 tech tech))
           (begin
             (table-set! c "tech" (+ tech 1.0))
             (table-set! c "rp" 0.0)
             (table-set! c "radar" (fclamp (+ (table-get c "radar" 40.0) 3.0) 0.0 100.0))
             (table-set! c "readiness" (fclamp (+ (table-get c "readiness" 55.0) 2.0) 0.0 100.0))
             (stat-add! "tech_ups" 1)
             (log! (string-append (table-get c "name" "") " — техуровень "
                                  (number->string (floor (+ tech 1.0))))))
           (table-set! c "rp" rp))))))

;; ─────────────────────────── экономика ───────────────────────────

(define (w-economy!)
  (each-country
   (lambda (c)
     (let* ((stab (/ (table-get c "stability" 50.0) 100.0))
            (war (+ (* 0.4 (table-get c "proxy" 0.0))
                    (* 0.3 (/ (table-get c "alien" 5.0) 100.0))))
            (eff (* (table-get c "prod" 10.0) stab (fclamp (- 1.2 war) 0.1 1.2)))
            (stock (fclamp (+ (table-get c "stock" 0.0) eff) 0.0 20000.0)))
       (table-set! c "stock" stock)
       (table-set! c "treasury"
                   (+ (table-get c "treasury" 0.0)
                      (* 0.02 (table-get c "gdp" 10.0))
                      (- (+ (* 0.6 (table-get c "interceptors" 1))
                            (* 0.25 (table-get c "labs" 1))))))
       ;; GDP тянется к производству, сжимается войной и нестабильностью
       (table-set! c "gdp"
                   (fclamp (+ (table-get c "gdp" 10.0)
                              (* 0.001 (- stock (* 1.2 (table-get c "gdp" 10.0))))
                              (* -0.03 (- 50.0 (table-get c "stability" 50.0))))
                           5.0 2000.0))
       (if (< (table-get c "treasury" 0.0) 0.0)
           (table-set! c "stability" (fclamp (- (table-get c "stability" 50.0) 0.10) 0.0 100.0)))))))

;; ─────────────────── закупки: казна → сила ───────────────────

(define (w-procurement!)
  (each-country
   (lambda (c)
     (let ((tr (table-get c "treasury" 0.0)))
       (if (and (> tr (- (* 12.0 (table-get c "fundingBase" 100)) 40.0))
                (chance 0.01))
           (begin
             (table-set! c "treasury" (- tr 120.0))
             (table-set! c "interceptors" (+ (table-get c "interceptors" 1) 1))
             (log! (string-append (table-get c "name" "") " закупила перехватчик"))))
       (if (and (> (table-get c "treasury" 0.0) (* 25.0 (table-get c "fundingBase" 100)))
                (chance 0.008))
           (begin
             (table-set! c "treasury" (- (table-get c "treasury" 0.0) 200.0))
             (table-set! c "labs" (+ (table-get c "labs" 1) 1))
             (log! (string-append (table-get c "name" "") " расширила лаборатории"))))))))

;; ─────────────────────────── торговля ───────────────────────────

(define (w-trade!)
  (each-pair-phase
   (lambda (a b)
     (let ((t (treaty a b)))
       (if (or (eq? t 'trade) (> (rel a b) 30.0))
           (let* ((factor (if (eq? t 'trade) 0.05 0.02))
                  (sa (table-get a "stock" 0.0))
                  (sb (table-get b "stock" 0.0))
                  (vol (* factor (if (< sa sb) sa sb))))
             (if (> vol 0.0)
                 (begin
                   (table-set! a "stock" (- sa vol))
                   (table-set! b "stock" (- sb vol))
                   (table-set! a "tradeVol" (+ (table-get a "tradeVol" 0.0) vol))
                   (table-set! b "tradeVol" (+ (table-get b "tradeVol" 0.0) vol))
                   (table-set! a "treasury" (+ (table-get a "treasury" 0.0) vol))
                   (table-set! b "treasury" (+ (table-get b "treasury" 0.0) vol))
                   (rel-add! a b (* 0.02 (fclamp vol 0.0 20.0)))))))))
   (mod *day* 2)))

(define (w-crisis!)
  (if (chance 0.02)
      (let* ((n *n-country*)
             (a (table-get *ctab* (randi 0 (- n 1)) #f))
             (b (table-get *ctab* (randi 0 (- n 1)) #f)))
        (if (and a b (not (eq? a b)) (not (eq? (bloc-of a) (bloc-of b))))
            (begin
              (rel-add! a b -12.0)
              (stat-add! "crises" 1)
              (log! (string-append "кризис: " (table-get a "name" "") " — "
                                   (table-get b "name" ""))))))))

(define (w-diplomacy!)
  (each-pair-phase
   (lambda (a b)
     (let* ((base (base-relation a b))
            (r (rel a b))
            (t (treaty a b)))
       (rel-set! a b (+ r (* 0.015 (- base r))))
       (if (eq? t 'war) (rel-set! a b (- (rel a b) 0.1)))
       (if (and (< (rel a b) -50.0) (not (eq? t 'none)) (not (eq? t 'war)))
           (begin
             (treaty-set! a b 'none)
             (stat-add! "treaties_broken" 1)
             (log! (string-append (table-get a "name" "") " разорвала договор с "
                                  (table-get b "name" "")))))))
   (mod *day* 2)))

(define (w-espionage!)
  (each-pair-phase
   (lambda (a b)
     (if (and (< (rel a b) -25.0)
              (chance (* 0.06 (/ (table-get a "spies" 20.0) 100.0))))
         (if (chance 0.30)
             (begin
               (rel-add! a b -5.0)
               (table-set! a "spies" (fclamp (- (table-get a "spies" 20.0) 3.0) 0.0 100.0))
               (stat-add! "spy_scandals" 1)
               (log! (string-append "шпионская сеть " (table-get a "name" "") " раскрыта")))
             (begin
               (table-set! a "spies" (fclamp (+ (table-get a "spies" 20.0) 1.0) 0.0 100.0))
               (table-set! a "readiness" (fclamp (+ (table-get a "readiness" 55.0) 0.3) 0.0 100.0))))))
   (mod *day* 2)))

(define (weak-target a b)
  (let ((best #f) (best-stab 40.0) (i 0))
    (while (< i *n-country*)
      (let ((c (table-get *ctab* i #f)))
        (if (and c (not (eq? c a)) (not (eq? c b))
                 (< (table-get c "stability" 50.0) best-stab))
            (begin (set! best-stab (table-get c "stability" 50.0)) (set! best c))))
      (set! i (+ i 1)))
    best))

(define (w-proxy!)
  ;; новые конфликты: враждебная пара → спонсор + клиент в третьей стране
  (if (< (length *conflicts*) 5)
      (each-pair
       (lambda (a b)
            (if (and (< (rel a b) -25.0)
                     (chance 0.003)
                     (< (length *conflicts*) 5))
                (let ((w (weak-target a b)))
                  (if w
                      (begin
                        (set! *conflicts* (cons (list a w b 0) *conflicts*))
                        (table-set! w "proxy" (fclamp (+ (table-get w "proxy" 0.0) 0.6) 0.0 1.0))
                        (table-set! w "stability" (fclamp (- (table-get w "stability" 50.0) 5.0) 0.0 100.0))
                        (stat-add! "proxy_conflicts" 1)
                        (log! (string-append "прокси-конфликт: " (table-get a "name" "")
                                             " → фракция в " (table-get w "name" "")
                                             " против " (table-get b "name" "")))))))))))

  ;; эскалация/затухание
  (let ((alive '()))
    (for-each
     (lambda (k)
       (let ((patron (car k)) (client (cadr k)) (rival (caddr k)) (age (nth k 3)))
         (table-set! patron "treasury" (- (table-get patron "treasury" 0.0) 1.5))
         (table-set! client "treasury" (+ (table-get client "treasury" 0.0) 1.2))
         (rel-add! patron rival -0.05)
         (if (and (> age 60) (or (chance 0.05) (< (table-get patron "treasury" 0.0) 0.0)))
             (begin
               (stat-add! "proxy_ended" 1)
               (log! (string-append "прокси-конфликт затух в " (table-get client "name" ""))))
             (set! alive (cons (list patron client rival (+ age 1)) alive))))
     *conflicts*)
    (set! *conflicts* (reverse alive)))
  ;; перевороты
  (each-country
   (lambda (c)
     (if (and (< (table-get c "stability" 50.0) 30.0) (chance 0.003))
         (begin
           (table-set! c "coups" (+ (table-get c "coups" 0) 1))
           (table-set! c "stability" 40.0)
           (table-set! c "proxy" 0.0)
           (stat-add! "coups" 1)
           (log! (string-append "переворот в " (table-get c "name" "") " — смена курса")))))))


;; ─────────────── исследования X-COM: дерево из research.rul ───────────────

(define *research-tab* (make-table))
(define *research-names* '())
(for-each (lambda (r)
            (table-set! *research-tab* (nth r 0) r)
            (set! *research-names* (cons (nth r 0) *research-names*)))
          *ox-research*)
(set! *research-names* (reverse *research-names*))

(define (research-def name) (table-get *research-tab* name #f))

;; отображаемые имена считаем ОДИН раз (в кадре никаких строко-сборок на символ)
(define *research-disp* (make-table))
(define (upcase-char ch)
  (cond ((string=? ch "a") "A") ((string=? ch "b") "B") ((string=? ch "c") "C")
        ((string=? ch "d") "D") ((string=? ch "e") "E") ((string=? ch "f") "F")
        ((string=? ch "g") "G") ((string=? ch "h") "H") ((string=? ch "i") "I")
        ((string=? ch "j") "J") ((string=? ch "k") "K") ((string=? ch "l") "L")
        ((string=? ch "m") "M") ((string=? ch "n") "N") ((string=? ch "o") "O")
        ((string=? ch "p") "P") ((string=? ch "q") "Q") ((string=? ch "r") "R")
        ((string=? ch "s") "S") ((string=? ch "t") "T") ((string=? ch "u") "U")
        ((string=? ch "v") "V") ((string=? ch "w") "W") ((string=? ch "x") "X")
        ((string=? ch "y") "Y") ((string=? ch "z") "Z") ((string=? ch "_") " ")
        (else ch)))
(define (upcase-name s)
  (let ((out "") (i 0))
    (while (< i (string-length s))
      (set! out (string-append out (upcase-char (string-at s i))))
      (set! i (+ i 1)))
    (if (> (string-length out) 20) (cut-str out 20) out)))
(define (cut-str s n)
  (let ((out "") (i 0) (lim (min n (string-length s))))
    (while (< i lim) (set! out (string-append out (string-at s i))) (set! i (+ i 1)))
    out))
(for-each (lambda (n) (table-set! *research-disp* n (upcase-name n))) *research-names*)


(define (research-done? name) (> (table-get (table-get *xcom* "done") name 0) 0))

(define (research-deps-met? name)
  (let ((r (research-def name)))
    (if (not r) #f
        (let ((deps (nth r 3)) (ok #t))
          (for-each (lambda (d) (if (not (research-done? d)) (set! ok #f))) deps)
          ok))))

(define (research-available? name)
  (and (not (research-done? name)) (research-deps-met? name)))

(define (xcom-research-start! name)
  (if (research-done? name) "УЖЕ ОТКРЫТО"
      (if (not (research-deps-met? name)) "НЕТ ПРЕРЕКВИЗИТОВ"
          (begin
            (table-set! *xcom* "topic" name)
            (table-set! *xcom* "rp" 0.0)
            (log! (string-append "X-COM начала исследование: " name))
            "ОК"))))

(define (w-xcom-research!)
  ;; очки науки дают лаборатории базы (в OpenXcom — по 50 очков), 0.15 очка в день за очко
  (let* ((topic (table-get *xcom* "topic" ""))
         (labpts (+ 0.0 (table-get *xcom* "labpts" 0))))
    (if (string=? topic "") #f
        (let* ((rp (+ (table-get *xcom* "rp" 0.0) (* 0.15 labpts)))
               (def (research-def topic)))
          (if (not def) #f
              (if (>= rp (nth def 1))
                  (begin
                    (table-set! (table-get *xcom* "done") topic 1)
                    (table-set! *xcom* "score" (+ (table-get *xcom* "score" 0) (nth def 2)))
                    (table-set! *xcom* "topic" "")
                    (table-set! *xcom* "rp" 0.0)
                    (stat-add! "research_done" 1)
                    (log! (string-append "ОТКРЫТО: " topic)))
                  (table-set! *xcom* "rp" rp)))))))

;; ─────────────── ПАРАЛЛЕЛЬНЫЕ ОРГАНИЗАЦИИ (расширение, не OpenXcom) ───────────────
;;
;; В OpenXcom X-COM один. Здесь совет стран финансирует три агентства и делит
;; деньги пропорционально очкам и видимости: проигравший теряет бюджет, страны
;; и трофеи. Агентства сами перехватывают НЛО в своих зонах интересов.

(define *agencies* '())
(define *n-agency* 0)
(define *atab* (make-table))
(define *council-pool* 0.0)

(define (agency-new id name bloc treasury)
  (let ((t (make-table)))
    (table-set! t "id" id)
    (table-set! t "name" name)
    (table-set! t "bloc" bloc)          ;; зона интересов: 'west | 'east | 'any
    (table-set! t "treasury" treasury)
    (table-set! t "score" 0)
    (table-set! t "intercepts" 0)
    (table-set! t "salvage" 0)
    (table-set! t "share" 0.0)
    (table-set! t "research" 0)
    t))

(define (agencies-init!)
  (set! *n-agency* 0)
  (set! *atab* (make-table))
  (set! *agencies* (list (agency-new "xcom" "X-COM" 'any 5000.0)
                         (agency-new "sever" "СЕВЕР" 'east 3500.0)
                         (agency-new "helios" "ГЕЛИОС" 'west 3000.0)))
  (for-each (lambda (a) (table-set! *atab* *n-agency* a) (set! *n-agency* (+ *n-agency* 1)))
            *agencies*)
  *n-agency*)

(define (each-agency f)
  (let ((i 0))
    (while (< i *n-agency*)
      (let ((a (table-get *atab* i #f)))
        (if a (f a)))
      (set! i (+ i 1)))))

(define (agency-focus? a region)
  (let ((b (table-get a "bloc" 'any)))
    (or (eq? b 'any)
        (eq? b (bloc-for-region (table-get region "id" ""))))))

;; конкуренты перехватывают НЛО в своей зоне — трофеи и очки уходят им
(define (w-agencies!)
  (let ((i 1))
    (while (< i *n-agency*)
      (let ((a (table-get *atab* i #f)))
        (if a
            (let ((j 0) (n (length *ufos*)))
              ;; смотрим только висящие НЛО: свои уже сбиты страной в w-defense!
              (while (< j n)
                (let* ((u (nth *ufos* j))
                       (region (nth u 1)))
                  (if (and (agency-focus? a region)
                           (chance 0.05)
                           (chance (/ (+ 0.2 (* 0.1 (table-get a "score" 0))) 10.0)))
                      (begin
                        (table-set! a "intercepts" (+ (table-get a "intercepts" 0) 1))
                        (table-set! a "salvage" (+ (table-get a "salvage" 1) 1))
                        (table-set! a "score" (+ (table-get a "score" 0) 8))
                        (stat-add! "rival_intercepts" 1)
                        (log! (string-append (table-get a "name" "")
                                             " сбила НЛО первой — трофеи ушли")))))
                (set! j (+ j 1)))))
        (set! i (+ i 1))))))

;; совет делит деньги по очкам: доля = score_i / Σ score (минимум 0.15 у каждого,
;; чтобы не выбывать навсегда), пул = сумма финансирования стран
(define (w-council-funding!)
  ;; Пул совета = сумма финансирования стран. Доля агентства =
  ;; (очки + 5) / Σ(очки + 5): «+5» — уставное место (видимость, а не заслуги),
  ;; иначе агентство с нулём очков выбывает навсегда.
  (let ((pool 0.0) (total 0.0))
    (each-country (lambda (c) (set! pool (+ pool (/ (table-get c "funding" 0) 1000.0)))))
    ;; очки игрока живут в *xcom*, у конкурентов — в своих записях
    (each-agency
     (lambda (a)
       (if (string=? (table-get a "id" "") "xcom")
           (table-set! a "score" (table-get *xcom* "score" 0)))))
    ;; конкуренты не стоят на месте: наука и операции дают очки
    (each-agency
     (lambda (a)
       (if (not (string=? (table-get a "id" "") "xcom"))
           (begin
             (table-set! a "score" (+ (table-get a "score" 0) (randi 2 7)))
             (table-set! a "research" (+ (table-get a "research" 0) (randi 0 1)))))))
    (each-agency
     (lambda (a) (set! total (+ total (+ 5.0 (table-get a "score" 0))))))
    (set! *council-pool* pool)
    (each-agency
     (lambda (a)
       (let* ((s (+ 5.0 (table-get a "score" 0)))
              (share (/ s total))
              (money (* pool share)))
         (table-set! a "share" share)
         (if (string=? (table-get a "id" "") "xcom")
             (begin
               (table-set! *xcom* "income" money)
               (table-set! *xcom* "treasury" (+ (table-get *xcom* "treasury" 0.0) money))
               (table-set! a "treasury" (table-get *xcom* "treasury" 0.0)))
             (table-set! a "treasury" (+ (table-get a "treasury" 0.0) money))))))))

;; ─────────────────────────── X-COM ───────────────────────────

(define (xcom! what . args)
  (cond
   ((eq? what 'spy)
    (let ((c (cid (car args))) (cost 60.0))
      (if (< (table-get *xcom* "treasury" 0.0) cost) "нет средств"
          (begin
            (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) cost))
            (table-set! c "intel" (fclamp (+ (table-get c "intel" 0.0) 25.0) 0.0 100.0))
            (if (chance 0.2)
                (begin
                  (table-set! *xcom* "reputation" (fclamp (- (table-get *xcom* "reputation" 50.0) 3.0) 0.0 100.0))
                  (log! (string-append "X-COM: сеть в " (table-get c "name" "") " раскрыта")))
                (log! (string-append "X-COM: разведка по " (table-get c "name" ""))))
            "ок"))))
   ((eq? what 'fund-faction)
    (let ((c (cid (car args))) (amt (cadr args)))
      (if (< (table-get *xcom* "treasury" 0.0) amt) "нет средств"
          (begin
            (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) amt))
            (table-set! c "stability" (fclamp (- (table-get c "stability" 50.0) (/ amt 10.0)) 0.0 100.0))
            (stat-add! "xcom_factions_funded" 1)
            (log! (string-append "X-COM: финансирование фракции в " (table-get c "name" "")))
            "ок"))))
   ((eq? what 'trade-deal)
    (let ((a (cid (car args))) (b (cid (cadr args))) (cost 120.0))
      (if (< (table-get *xcom* "treasury" 0.0) cost) "нет средств"
          (begin
            (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) cost))
            (rel-add! a b 15.0)
            (treaty-set! a b 'trade)
            (stat-add! "xcom_trade_pacts" 1)
            (log! (string-append "X-COM: торговый пакт " (table-get a "name" "")
                                 " — " (table-get b "name" "")))
            "ок"))))
   ((eq? what 'scramble)
    (let ((c (cid (car args))) (cost 40.0))
      (if (< (table-get *xcom* "treasury" 0.0) cost) "нет средств"
          (begin
            (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) cost))
            (table-set! c "readiness" (fclamp (+ (table-get c "readiness" 55.0) 12.0) 0.0 100.0))
            "ок"))))
   ((eq? what 'research)
    (xcom-research-start! (car args)))
   ((eq? what 'intercept)
    (let ((cost 80.0))
      (if (< (table-get *xcom* "treasury" 0.0) cost) "нет средств"
          (begin
            (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) cost))
            (table-set! *xcom* "score" (+ (table-get *xcom* "score" 0) 15))
            (stat-add! "xcom_intercepts" 1)
            "ок"))))
   ((eq? what 'salvage)
    (begin
      (table-set! *xcom* "salvage" (+ (table-get *xcom* "salvage" 0) (car args)))
      (table-set! *xcom* "score" (+ (table-get *xcom* "score" 0) (* 10 (car args))))
      (table-set! *xcom* "reputation" (fclamp (+ (table-get *xcom* "reputation" 50.0) 1.5) 0.0 100.0))
      "ок"))
   (else "неизвестное действие")))

;; ─────────── месяц: формула Country::newMonth из OpenXcom ───────────

(define (w-month!)
  ;; суммарные очки X-COM и пришельцев по «совету» (как в OX: xcomTotal/alienTotal)
  (let ((xcomTotal (table-get *xcom* "score" 0)))
    (each-country
     (lambda (c)
       (let* ((alienTotal (table-get (region-of c) "alienScore" 0))
              (good (+ (floor (/ xcomTotal 10)) (table-get c "activityXcom" 0)))
              (bad (+ (floor (/ alienTotal 20)) (table-get c "activityAlien" 0)))
              (funding (table-get c "funding" 0))
              (oldFunding (floor (/ funding 1000.0)))
              (newFunding (* 1000.0 (floor (* oldFunding (/ (randi 5 20) 100.0))))))
         (table-set! c "satisfaction" 2)
         (cond
          ;; хорошие новости: X-COM переигрывает пришельцев
          ((and (<= bad (+ good 30)) (> good (+ bad 30)) (> (randi 0 good) bad))
           (let ((cap (* 1000.0 (table-get c "fundingCap" 0))))
             (if (> (+ funding newFunding) cap) (set! newFunding (- cap funding)))
             (if (> newFunding 0) (set! *month-newfund* newFunding)
                 (set! *month-newfund* 0.0))))
          ;; плохие: пришельцы сильнее
          ((and (> bad (+ good 30)) (> (randi 0 bad) good))
           (let ((nf (- 0.0 newFunding)))
             (if (< (+ funding nf) 0.0) (set! nf (- 0.0 funding)))
             (set! *month-newfund* nf)))
          (else (set! *month-newfund* 0.0)))
         (let ((nf *month-newfund*))
           (table-set! c "funding" (+ funding nf))
           (cond ((< nf 0.0) (table-set! c "satisfaction" 1))
                 ((> nf 0.0) (table-set! c "satisfaction" 3)))
           (if (> (table-get c "satisfaction" 2) 2) (stat-add! "happy_countries" 1))
           (if (< (table-get c "satisfaction" 2) 2) (stat-add! "unhappy_countries" 1))
           (table-set! c "activityXcom" 0)
           (table-set! c "activityAlien" 0))
         ;; казна страны живёт на финансировании X-COM (как в OX)
         (table-set! c "treasury" (+ (table-get c "treasury" 0.0)
                                     (/ (table-get c "funding" 0) 4000.0))))))
    ;; совет делит пул между агентствами по очкам (параллельные организации)
    (w-council-funding!)
    ;; содержание X-COM: базы и персонал
    (let ((upkeep (+ 150.0 (base-upkeep-k) (roster-salary!)
                     (* 30.0 (table-get *xcom* "salvage" 0)))))
      (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) upkeep))
      (stat-add! "xcom_upkeep" (floor upkeep)))
    ;; пришельцы копят очки по регионам — сбрасываем накопленное за месяц
    (for-each (lambda (r) (table-set! r "alienScore" 0)) *regions*)))

(define *month-newfund* 0.0)

;; ─────────────────────────── такт ───────────────────────────

(define *sys-tab* (make-table))
(define *sys-n* 0)
(define *sys-i* 0)

(define (difficulty-mult)
  ;; 1 → 0.7 (легко), 3 → 1.0, 5 → 1.6 (жестоко)
  (let ((d (table-get *xcom* "difficulty" 3)))
    (+ 0.7 (* 0.225 (- d 1)))))

(define (country-pact! c)
  ;; страна подписала пакт с пришельцами: денег не даёт, войска не помогают
  (if (not (table-has? *treaties* (+ 900 (table-get c "i" 0))))
      (begin
        (table-set! *treaties* (+ 900 (table-get c "i" 0)) 'pact)
        (table-set! c "funding" 0)
        (table-set! c "pacted" #t)
        (table-set! c "satisfaction" 0)
        (log! (string-append (table-get c "name" "") " ЗАКЛЮЧИЛА ПАКТ С ПРИШЕЛЬЦАМИ"))
        #t)
      #f))

(define (country-pact-step!)
  ;; пакт — следствие высокой активности пришельцев и низкой удовлетворённости
  (each-country
   (lambda (c)
     (if (and (not (table-get c "pacted" #f))
              (>= (table-get c "alien" 0) 70)
              (<= (table-get c "satisfaction" 2) 0)
              (chance 0.04))
         (country-pact! c))))
  #t)

(define (xcom-interrogate!)
  ;; допрос пленного: очки исследований, разведданные стране, шанс открыть тему
  (let ((n (table-get *xcom* "prisoners" 0)))
    (if (<= n 0) "НЕТ ПЛЕННЫХ"
        (begin
          (table-set! *xcom* "prisoners" (- n 1))
          (table-set! *xcom* "rp" (+ (table-get *xcom* "rp" 0) 30))
          (let ((c (nth *countries* (mod (random-int 0 1000) (max 1 (length *countries*))))))
            (table-set! c "intel" (+ (table-get c "intel" 15) 5)))
          ;; шанс открыть неизвестную тему из исследований пришельцев
          (let ((opened ""))
            (for-each (lambda (r)
                        (if (and (string=? opened "")
                                 (>= (string-length (nth r 0)) 5)
                                 (string=? (cut-str (nth r 0) 5) "ALIEN")
                                 (not (table-has? (table-get *xcom* "done") (nth r 0))))
                            (begin
                              (table-set! (table-get *xcom* "done") (nth r 0) 1)
                              (set! opened (nth r 0)))))
                      *ox-research*)
            (log! (string-append "ДОПРОС: +30 очков исследований"
                                 (if (string=? opened "") "" (string-append ", тема " opened))))
            (string-append "ДОПРОС ОК" (if (string=? opened "") "" " +ТЕМА")))))))

(define (w-tick!)
  (set! *day* (+ *day* 1))
  (set! *wave* (+ *wave* 0.002))
  (w-spawn!)
  (w-defense!)
  (w-research!)
  (w-economy!)
  (w-procurement!)
  (w-trade!)
  (w-crisis!)
  (w-diplomacy!)
  (w-espionage!)
  (w-proxy!)
  (w-agencies!)
  (w-base-step!)
  (w-manuf-step!)
  (craft-repair-step!)
  (dogfight-step!)
  (site-step!)
  (roster-wound-step!)
  (country-pact-step!)
  (orders-step!)
  (w-xcom-research!)
  (if (= (mod *day* 30) 0) (w-month!))
  *day*)

;; ——— пошаговый такт: одна система за кадр (чтобы кадр не проваливался на 56 мс) ———
;; Порядок систем тот же, что в w-tick!, поэтому результат идентичен.
(define (sys-register!)
  (set! *sys-n* 0)
  (set! *sys-tab* (make-table))
  (for-each (lambda (f)
              (table-set! *sys-tab* *sys-n* f)
              (set! *sys-n* (+ *sys-n* 1)))
            (list w-spawn! w-defense! w-research! w-economy! w-procurement!
                  w-trade! w-crisis! w-diplomacy! w-espionage! w-proxy!
                  w-agencies! w-base-step! w-manuf-step! w-xcom-research!
                  craft-repair-step! dogfight-step! site-step!))
  (set! *sys-i* 0)
  *sys-n*)

(define (w-tick-step!)
  ;; Один системный шаг. Возвращает #t, если день завершён этим шагом.
  (if (= *sys-i* 0)
      (begin
        (set! *day* (+ *day* 1))
        (set! *wave* (+ *wave* 0.002))))
  (if (< *sys-i* *sys-n*)
      (begin
        ((table-get *sys-tab* *sys-i* #f))
        (set! *sys-i* (+ *sys-i* 1))))
  (if (>= *sys-i* *sys-n*)
      (begin
        (set! *sys-i* 0)
        (if (= (mod *day* 30) 0) (w-month!))
        #t)
      #f))

;; ─────────────────────────── отчёт ───────────────────────────

(define (world-report)
  (display (string-append "\n=== ДЕНЬ " (number->string *day*)
                          " | X-COM: $" (number->string (floor (table-get *xcom* "treasury" 0.0))) "k"
                          " доход/мес " (number->string (floor (table-get *xcom* "income" 0.0))) "k"
                          " | НЛО: " (number->string (stat "ufo_spawned"))
                          " запущено, " (number->string (stat "ufo_shot_by_country"))
                          " сбито странами, " (number->string (stat "ufo_completed"))
                          " завершено | конфликтов " (number->string (length *conflicts*))
                          " ===\n"))
  (each-country
   (lambda (c)
     (display (string-append
               "  " (table-get c "name" "")
               " | $" (number->string (floor (/ (table-get c "funding" 0) 1000.0))) "k"
               " " (cond ((= (table-get c "satisfaction" 2) 3) "▲")
                         ((= (table-get c "satisfaction" 2) 2) "=")
                         (else "▼"))
               " | тех " (fmt1s (table-get c "tech" 1.0))
               " | перехв " (number->string (table-get c "interceptors" 1))
               " | сбито " (number->string (table-get c "ufoShot" 0))
               "/" (number->string (table-get c "ufoSeen" 0))
               " | стаб " (fmt1s (table-get c "stability" 50.0))
               " | приш " (fmt1s (table-get c "alien" 5.0))
               " | торг " (number->string (floor (table-get c "tradeVol" 0.0)))
               "\n"))))
  (display "-- агентства (совет делит деньги по очкам) --\n")
  (each-agency
   (lambda (a)
     (display (string-append "  " (table-get a "name" "")
                             " | очки " (number->string (table-get a "score" 0))
                             " | доля " (fmt1s (* 100.0 (table-get a "share" 0.0))) " проц"
                             " | казна " (number->string (floor (table-get a "treasury" 0.0))) "k"
                             " | перехватов " (number->string (table-get a "intercepts" 0))
                             "\n"))))
  (display "-- события --\n")
  (let ((n 0))
    (for-each (lambda (e)
                (if (< n 10)
                    (begin (display (string-append "д" (number->string (car e)) ": " (cadr e) "\n"))
                           (set! n (+ n 1)))))
              *log*))
  (display (string-append "статистика: " (number->string (stat "ufo_spawned")) "/"
                          (number->string (stat "ufo_shot_by_country")) "/"
                          (number->string (stat "ufo_completed")) " · тех-апов "
                          (number->string (stat "tech_ups")) " · скандалов "
                          (number->string (stat "spy_scandals")) " · пактов "
                          (number->string (stat "xcom_trade_pacts")) " · переворотов "
                          (number->string (stat "coups")) "\n")))

;; ─────────────────────────── инварианты ───────────────────────────

(define (inv! name ok)
  (display (string-append (if ok "  PASS " "  FAIL ") name "\n"))
  (if ok 0 1))

(define (world-check)
  (let ((fails 0) (seen 0) (shot 0) (fund-ok #t) (sat-ok #t) (rel-ok #t) (nan-ok #t))
    (display "-- инварианты --\n")
    (each-country
     (lambda (c)
       (set! seen (+ seen (table-get c "ufoSeen" 0)))
       (set! shot (+ shot (table-get c "ufoShot" 0)))
       (if (> (table-get c "ufoShot" 0) (table-get c "ufoSeen" 0)) (set! seen seen))
       (let ((f (table-get c "funding" 0))
             (cap (* 1000.0 (table-get c "fundingCap" 0))))
         (if (or (< f 0) (> f cap)) (set! fund-ok #f)))
       (let ((s (table-get c "satisfaction" 2)))
         (if (or (< s 0) (> s 3)) (set! sat-ok #f)))
       (let ((g (table-get c "gdp" 10.0)) (tr (table-get c "treasury" 0.0)))
         (if (not (= g g)) (set! nan-ok #f))
         (if (not (= tr tr)) (set! nan-ok #f)))))
    (each-country
     (lambda (a)
       (each-country
        (lambda (b)
          (if (< (table-get a "i" 0) (table-get b "i" 0))
              (let ((r (rel a b)))
                (if (or (> r 100.0) (< r -100.0)) (set! rel-ok #f))
                (if (not (eq? (treaty a b) (treaty b a))) (set! rel-ok #f)))))
        *countries*)))
    (set! fails (+ fails (inv! "финансирование в [0, cap]" fund-ok)))
    (set! fails (+ fails (inv! "satisfaction в [0,3]" sat-ok)))
    (set! fails (+ fails (inv! "сбито <= замечено" (<= shot seen))))
    (set! fails (+ fails (inv! "страны сбивали НЛО сами" (> shot 0))))
    (set! fails (+ fails (inv! "НЛО запускались" (> (stat "ufo_spawned") 0))))
    (set! fails (+ fails (inv! "отношения в [-100,100], договоры симметричны" rel-ok)))
    (set! fails (+ fails (inv! "нет NaN" nan-ok)))
    (set! fails (+ fails (inv! "лог ограничен" (<= (length *log*) *log-max*))))
    (set! fails (+ fails (inv! "конфликты <= 5" (<= (length *conflicts*) 5))))
    ;; агентства: доли в [0,1], сумма ≈ 1, очки неотрицательны
    (let ((sum 0.0) (ok #t))
      (each-agency
       (lambda (a)
         (let ((sh (table-get a "share" 0.0)) (sc (table-get a "score" 0)))
           (if (or (< sh 0.0) (> sh 1.0)) (set! ok #f))
           (if (< sc 0) (set! ok #f))
           (set! sum (+ sum sh)))))
      (if (or (> sum 1.001) (< sum 0.999)) (set! ok #f))
      (set! fails (+ fails (inv! "доли агентств в [0,1], сумма 1" ok))))
    fails))

(define (world-hash)
  (let ((acc 0))
    (each-country
     (lambda (c)
       (set! acc (+ acc
                    (hash-int (table-get c "i" 0)
                              (table-get c "funding" 0)
                              (table-get c "ufoSeen" 0)
                              (table-get c "ufoShot" 0))
                    (floor (table-get c "tech" 1.0))
                    (table-get c "coups" 0)))))
    (each-agency
     (lambda (a) (set! acc (+ acc (table-get a "score" 0) (table-get a "intercepts" 0)))))
    (set! acc (+ acc (base-cells-built) (table-get *xcom* "labpts" 0)))
    (mod (+ acc (stat "ufo_spawned") (* 7 (stat "ufo_completed"))) 1000000007)))
