;; world.lisp — ДЕТЕРМИНИРОВАННЫЙ ЖИВОЙ МИР (ядро мета-слоя для OpenXcom-порта)
;;
;; Модель: N стран, у каждой экономика (производство/казна/GDP), наука (лаборатории,
;; техуровень), ПВО (перехватчики, готовность, радар), стабильность, влияние пришельцев.
;; Страны САМИ: сбивают НЛО, исследуют, торгуют, производят, ввязываются в прокси-конфликты.
;; X-COM — игрок: финансирование, шпионаж, подкуп фракций, дипломатия, заказ перехватов.
;;
;; Контракт детерминизма: вся случайность — через (random-seed)/(random-int)/(random-range),
;; порядок обхода фиксирован (индексы стран), таблицы не влияют на порядок систем.
;; Сложность такта: O(C^2) на пары (торговля/дипломатия/шпионаж) + O(C*K) на конфликты.

(load "assets/lisp/core.lisp")

;; ─────────────────────────── утилиты ───────────────────────────

(define (chance p) (< (random-range 0.0 1.0) p))
(define (safe-div a b) (if (= b 0.0) 0.0 (/ a b)))
(define (fclamp v lo hi) (if (< v lo) lo (if (> v hi) hi v)))
(define (pair-key a b)
  (let ((i (table-get a "i" 0)) (j (table-get b "i" 0)))
    (+ (* 1000 (if (< i j) i j)) (if (< i j) j i))))

;; ─────────────────────────── конфиг ───────────────────────────

;; 18 стран, как у X-COM: западный блок / восточный / внеблоковые / юг
(define *cfg*
  (list
   (list "usa"      "США"            'west   340 100.0 40 8 95 78 90)
   (list "canada"   "Канада"         'west    40  38.0  8 2 40 70 60)
   (list "uk"       "Великобритания" 'west    68  72.0 14 4 80 72 70)
   (list "france"   "Франция"        'west    68  70.0 15 4 78 68 72)
   (list "germany"  "Германия"       'west    84  88.0 20 4 75 80 85)
   (list "italy"    "Италия"         'west    59  52.0  9 3 55 62 65)
   (list "spain"    "Испания"        'west    48  46.0  8 2 50 64 60)
   (list "japan"    "Япония"         'west   124  96.0 22 4 88 86 95)
   (list "australia" "Австралия"     'west    27  40.0  6 2 60 74 55)
   (list "mexico"   "Мексика"        'west   130  34.0  6 1 30 46 40)
   (list "russia"   "Россия"         'east   144  58.0 14 6 70 52 62)
   (list "china"    "Китай"          'east  1410 120.0 34 7 82 70 98)
   (list "india"    "Индия"          'south  1400  62.0 12 3 45 55 58)
   (list "brazil"   "Бразилия"       'south   216  44.0  8 2 35 50 52)
   (list "nigeria"  "Нигерия"        'south   222  16.0  2 1 15 32 24)
   (list "egypt"    "Египет"         'south   110  18.0  3 2 40 44 30)
   (list "argentina" "Аргентина"     'south    46  22.0  4 1 28 40 34)
   (list "safrica"  "ЮАР"            'south    61  26.0  5 2 32 48 38)))

(define *countries* '())
(define *relations* (make-table))
(define *treaties* (make-table))
(define *conflicts* '())
(define *log* '())
(define *day* 0)
(define *log-max* 200)
(define *xcom* (make-table))   ;; организация-игрок
(define *wave* 1.0)              ;; глобальная волна пришельцев (1.0 → растёт)

;; ─────────────────────────── события ───────────────────────────

(define (log! text)
  (set! *log* (cons (list *day* text) *log*))
  (if (> (length *log*) *log-max*)
      (set! *log* (reverse (cdr (reverse *log*))))))

(define (log->string e)
  (string-append "д" (number->string (car e)) ": " (cadr e)))

;; ─────────────────────────── создание мира ───────────────────────────

(define (country-new i spec)
  (let ((t (make-table))
        (id (car spec)) (name (cadr spec)) (bloc (caddr spec)))
    (table-set! t "i" i)
    (table-set! t "id" id)
    (table-set! t "name" name)
    (table-set! t "bloc" bloc)
    (table-set! t "pop" (nth spec 3))
    (table-set! t "gdp" (nth spec 4))
    (table-set! t "treasury" (* 10.0 (nth spec 4)))
    (table-set! t "labs" (nth spec 5))          ;; лаборатории
    (table-set! t "tech" 1.0)                   ;; техуровень (растёт)
    (table-set! t "rp" 0.0)                     ;; накопленные очки науки
    (table-set! t "interceptors" (nth spec 6))
    (table-set! t "readiness" 60.0)             ;; готовность ПВО 0..100
    (table-set! t "radar" (nth spec 7))         ;; покрытие радаром 0..100
    (table-set! t "stability" (nth spec 8))     ;; стабильность 0..100
    (table-set! t "prod" (nth spec 9))          ;; производство (усл. ед/день)
    (table-set! t "stock" 50.0)                 ;; склад продукции
    (table-set! t "alien" 5.0)                  ;; давление пришельцев 0..100
    (table-set! t "ufo_seen" 0)
    (table-set! t "ufo_shot" 0)
    (table-set! t "trade_vol" 0.0)
    (table-set! t "spies" 20.0)                 ;; своя разведсеть
    (table-set! t "intel" 0.0)                  ;; что X-COM знает (0..100)
    (table-set! t "proxy" 0.0)                  ;; вовлечённость в прокси-войны
    (table-set! t "coups" 0)
    (table-set! t "techs" (make-table))
    t))

(define (world-new seed)
  (random-seed seed)
  (set! *day* 0)
  (set! *log* '())
  (set! *conflicts* '())
  (set! *relations* (make-table))
  (set! *treaties* (make-table))
  (let ((i 0))
    (set! *countries* '())
    (for-each (lambda (spec)
                (set! *countries* (cons (country-new i spec) *countries*))
                (set! i (+ i 1)))
              *cfg*)
    (set! *countries* (reverse *countries*)))
  ;; базовые отношения: внутри блока +35, между западом и востоком -25, иначе 0
  (for-each
   (lambda (a)
     (for-each
      (lambda (b)
        (if (< (table-get a "i" 0) (table-get b "i" 0))
            (table-set! *relations* (pair-key a b) (iso-relation a b) 0.0)))
      *countries*))
   *countries*)
  ;; X-COM
  (set! *xcom* (make-table))
  (table-set! *xcom* "treasury" 500.0)
  (table-set! *xcom* "income" 0.0)
  (table-set! *xcom* "kills" 0)
  (table-set! *xcom* "salvage" 0)
  (table-set! *xcom* "reputation" 50.0)
  (log! "X-COM развёрнут. 18 стран, война с пришельцами."))

(define (iso-relation a b)
  (let ((ba (table-get a "bloc" 'x)) (bb (table-get b "bloc" 'x)))
    (cond ((eq? ba bb) 35.0)
          ((and (or (eq? ba 'west) (eq? bb 'west))
                (or (eq? ba 'east) (eq? bb 'east))) -25.0)
          ((and (or (eq? ba 'west) (eq? bb 'west))
                (or (eq? ba 'south) (eq? bb 'south))) 5.0)
          (else 0.0))))

;; доступ
(define (rel a b) (table-get *relations* (pair-key a b) 0.0))
(define (rel-set! a b v) (table-set! *relations* (pair-key a b) (fclamp v -100.0 100.0)))
(define (rel-add! a b d) (rel-set! a b (+ (rel a b) d)))
(define (treaty a b) (table-get *treaties* (pair-key a b) 'none))
(define (treaty-set! a b t) (table-set! *treaties* (pair-key a b) t))
(define (by-id id)
  (let ((found #f))
    (for-each (lambda (c) (if (string=? (table-get c "id" "") id) (set! found c))) *countries*)
    found))

;; ─────────────────────── волна пришельцев ───────────────────────

(define (w-alien-wave!)
  ;; давление пришельцев растёт глобально: мир должен реагировать, а не стоять
  (set! *wave* (+ *wave* 0.004))
  (for-each
   (lambda (c)
     (table-set! c "alien" (fclamp (+ (table-get c "alien" 5.0) (* 0.10 *wave*)) 0.0 100.0)))
   *countries*))

;; ─────────────────── закупки: казна превращается в силу ───────────────────

(define (w-procurement!)
  ;; страны сами решают, что покупать: перехватчики (120) или лаборатории (200).
  ;; Это сток денег: без него казна растёт линейно и мир «не живёт».
  (for-each
   (lambda (c)
     (let ((tr (table-get c "treasury" 0.0)))
       ;; при высоком давлении пришельцев — приоритет ПВО
       (if (and (> tr 250.0) (chance (* 0.02 (/ (table-get c "alien" 5.0) 20.0))))
           (begin
             (table-set! c "treasury" (- tr 120.0))
             (table-set! c "interceptors" (+ (table-get c "interceptors" 0) 1))
             (log! (string-append (table-get c "name" "") " закупила перехватчик"))))
       (if (and (> tr 300.0) (chance 0.012))
           (begin
             (table-set! c "treasury" (- (table-get c "treasury" 0.0) 200.0))
             (table-set! c "labs" (+ (table-get c "labs" 0) 1))
             (log! (string-append (table-get c "name" "") " расширила лаборатории"))))))
   *countries*))

;; ─────────────────────────── экономика ───────────────────────────

(define (war-penalty c)
  (+ (* 0.5 (table-get c "proxy" 0.0)) (* 0.3 (table-get c "alien" 0.0))))

(define (w-economy!)
  (for-each
   (lambda (c)
     ;; производство падает от войны/нестабильности/давления пришельцев
     (let* ((stab (/ (table-get c "stability" 50.0) 100.0))
            (eff (* (table-get c "prod" 10.0) stab
                    (- 1.5 (/ (fclamp (war-penalty c) 0.0 1.4) 1.5))))
            (produced eff)
            (stock (fclamp (+ (table-get c "stock" 0.0) produced) 0.0 5000.0)))
       (table-set! c "stock" stock)
       ;; налоги и содержание армии/науки
       (let ((tax (* (table-get c "gdp" 0.0) 0.02))
             (upkeep (+ (* (table-get c "interceptors" 0) 1.5)
                        (table-get c "labs" 0))))
         (table-set! c "treasury" (- (+ (table-get c "treasury" 0.0) tax) upkeep))
         ;; GDP тянется к производству, страдает от нестабильности
         (table-set! c "gdp"
                     (fclamp (+ (table-get c "gdp" 0.0)
                                (* 0.01 (- (* 0.5 (table-get c "stock" 0.0))
                                           (* 0.2 (table-get c "gdp" 0.0))))
                               (* -0.05 (- 50.0 (table-get c "stability" 50.0))))
                             5.0 400.0))
         ;; казна не уходит в минус бесконечно: бедность бьёт по стабильности
         (if (< (table-get c "treasury" 0.0) 0.0)
             (table-set! c "stability" (- (table-get c "stability" 50.0) 0.15))))))
   *countries*))

;; ─────────────────────────── наука ───────────────────────────

(define (tech-cost tech) (* 100.0 tech tech))   ;; O(1), растёт квадратично

(define (w-research!)
  (for-each
   (lambda (c)
     (let* ((labs (table-get c "labs" 0))
            (tech (table-get c "tech" 1.0))
            (rp (+ (table-get c "rp" 0.0) (* labs tech 0.35))))
       (if (> rp (tech-cost tech))
           (begin
             (table-set! c "tech" (+ tech 1.0))
             (table-set! c "rp" 0.0)
             (table-set! (table-get c "techs") (number->string (+ tech 1.0)) 1)
             ;; техуровень 3+ даёт страны собственный радар-перехват, 5+ — антигравитация
             (if (> (+ tech 1.0) 3.0)
                 (table-set! c "readiness" (fclamp (+ (table-get c "readiness" 60.0) 2.0) 0.0 100.0)))
             (if (> (+ tech 1.0) 5.0)
                 (table-set! c "interceptors" (+ (table-get c "interceptors" 0) 1)))
             (log! (string-append (table-get c "name" "") " — техуровень "
                                  (number->string (floor (+ tech 1.0))))))
           (table-set! c "rp" rp))))
   *countries*))

;; ─────────────────────────── торговля O(C^2) ───────────────────────────

(define (w-trade!)
  (for-each
   (lambda (a)
     (for-each
      (lambda (b)
        (if (< (table-get a "i" 0) (table-get b "i" 0))
            (let ((t (treaty a b)) (r (rel a b)))
              ;; торговый пакт или просто хорошие отношения
              (let ((factor (cond ((eq? t 'trade) 0.03)
                                  ((eq? t 'war) 0.0)
                                  ((> r 20.0) 0.01)
                                  (else 0.0))))
                (if (> factor 0.0)
                    (let* ((vol (* factor (min (table-get a "stock" 0.0)
                                               (table-get b "stock" 0.0)))))
                      (table-set! a "stock" (- (table-get a "stock" 0.0) vol))
                      (table-set! b "stock" (- (table-get b "stock" 0.0) vol))
                      (table-set! a "trade_vol" (+ (table-get a "trade_vol" 0.0) vol))
                      (table-set! b "trade_vol" (+ (table-get b "trade_vol" 0.0) vol))
                      ;; торговля толкает отношения вверх
                      (rel-add! a b (* 0.01 (fclamp vol 0.0 5.0)))
                      (table-set! a "treasury" (+ (table-get a "treasury" 0.0) (* 0.5 vol)))
                      (table-set! b "treasury" (+ (table-get b "treasury" 0.0) (* 0.5 vol)))))))))
      *countries*))
   *countries*))

;; ─────────────────────────── ПВО: страны САМИ сбивают НЛО ───────────────────────────

(define (intercept-chance c)
  ;; готовность × перехватчики × давление пришельцев (защищают себя ожесточённее)
  (let* ((r (/ (table-get c "readiness" 60.0) 100.0))
         (n (table-get c "interceptors" 0))
         (a (/ (table-get c "alien" 5.0) 100.0))
         (air (safe-div (floor->f n) (+ (floor->f n) 3.0))))
    (* r air (+ 0.35 (* 0.65 a)))))
(define (floor->f x) (+ 0.0 x))

(define (w-defense!)
  (for-each
   (lambda (c)
     ;; сколько НЛО страна вообще заметила: радар + давление пришельцев
     (let ((seen (if (chance (* 0.25 *wave* (/ (table-get c "radar" 50.0) 100.0)
                              (+ 0.4 (/ (table-get c "alien" 5.0) 50.0))))
                     1 0)))
       (if (= seen 1)
           (begin
             (table-set! c "ufo_seen" (+ (table-get c "ufo_seen" 0) 1))
             (if (chance (intercept-chance c))
                 ;; сбили САМИ: X-COM теряет трофеи, страна — уверенность
                 (begin
                   (table-set! c "ufo_shot" (+ (table-get c "ufo_shot" 0) 1))
                   (table-set! c "stability" (fclamp (+ (table-get c "stability" 50.0) 0.4) 0.0 100.0))
                   (table-set! c "alien" (fclamp (- (table-get c "alien" 5.0) 0.8) 0.0 100.0))
                   (log! (string-append (table-get c "name" "") " сбила НЛО сама — X-COM без трофеев")))
                 ;; не сбили: давление пришельцев растёт, X-COM может успеть
                 (begin
                   (table-set! c "alien" (fclamp (+ (table-get c "alien" 5.0) 0.6) 0.0 100.0))
                   (table-set! c "stability" (fclamp (- (table-get c "stability" 50.0) 0.2) 0.0 100.0))))))))
   *countries*))

;; ─────────────────────────── дипломатия O(C^2) ───────────────────────────

(define (w-diplomacy!)
  (for-each
   (lambda (a)
     (for-each
      (lambda (b)
        (if (< (table-get a "i" 0) (table-get b "i" 0))
            (let* ((r (rel a b))
                   (iso (iso-relation a b))
                   (t (treaty a b)))
              ;; дрейф к изобаре блока + война тянет вниз
              (let ((drift (* 0.02 (- iso r))))
                (rel-set! a b (+ r drift)))
              (if (eq? t 'war)
                  (rel-set! a b (- (rel a b) 0.05)))
              ;; разрыв: очень плохие отношения снимают пакты
              (if (and (< (rel a b) -60.0) (not (eq? t 'none)) (not (eq? t 'war)))
                  (begin
                    (treaty-set! a b 'none)
                    (log! (string-append (table-get a "name" "") " разорвала договор с "
                                         (table-get b "name" ""))))))))
      *countries*))
   *countries*))

;; ─────────────────────────── шпионаж O(C^2) ───────────────────────────

(define (w-espionage!)
  (for-each
   (lambda (a)
     (for-each
      (lambda (b)
        (if (< (table-get a "i" 0) (table-get b "i" 0))
            ;; шпионят друг против друга при плохих отношениях или при войне
            (if (or (eq? (treaty a b) 'war) (< (rel a b) -30.0))
                (let ((pa (* 0.05 (safe-div (table-get a "spies" 20.0) 100.0))))
                  (if (chance pa)
                      (if (chance 0.35)
                          ;; поймали — скандал
                          (begin
                            (rel-add! a b -6.0)
                            (table-set! a "spies" (fclamp (- (table-get a "spies" 20.0) 3.0) 0.0 100.0))
                            (log! (string-append "шпионский скандал: разоблачена сеть "
                                                 (table-get a "name" ""))))
                          ;; удалось — узнали военный потенциал (растёт готовность к обороне)
                          (table-set! a "readiness"
                                      (fclamp (+ (table-get a "readiness" 60.0) 0.3) 0.0 100.0))))))))
      *countries*))
   *countries*))

;; ─────────────────────────── прокси-конфликты ───────────────────────────

(define (conflict-new patron client rival)
  (log! (string-append "прокси-конфликт: " (table-get patron "name" "")
                       " поддерживает " (table-get client "name" "")
                       " против " (table-get rival "name" "")))
  (list patron client rival 0))

(define (w-proxy!)
  ;; 1) новые конфликты: пара враждебных держав + слабая третья страна
  (for-each
   (lambda (a)
     (for-each
      (lambda (b)
        (if (and (< (table-get a "i" 0) (table-get b "i" 0))
                 (< (rel a b) -40.0)
                 (chance 0.004)
                 (< (length *conflicts*) 6))
            (let ((weak (weak-target a b)))
              (if weak
                  (begin
                    (set! *conflicts* (cons (conflict-new a weak b) *conflicts*))
                    (table-set! weak "proxy" (fclamp (+ (table-get weak "proxy" 0.0) 0.5) 0.0 1.0))
                    (table-set! weak "stability" (fclamp (- (table-get weak "stability" 50.0) 6.0) 0.0 100.0)))))))
      *countries*))
   *countries*)
  ;; 2) эскалация/затухание существующих
  (let ((alive '()))
    (for-each
     (lambda (k)
       (let ((patron (car k)) (client (cadr k)) (rival (caddr k)) (age (nth 3 k)))
         ;; спонсоры тратят казну, клиент живёт на этом
         (table-set! patron "treasury" (- (table-get patron "treasury" 0.0) 2.0))
         (table-set! client "treasury" (+ (table-get client "treasury" 0.0) 1.5))
         (rel-add! patron rival -0.08)
         (if (and (> age 40) (or (chance 0.05) (< (table-get patron "treasury" 0.0) 0.0)))
             (begin
               (table-set! client "proxy" (fclamp (- (table-get client "proxy" 0.0) 0.3) 0.0 1.0))
               (log! (string-append "прокси-конфликт затух: " (table-get client "name" ""))))
             (set! alive (cons (list patron client rival (+ age 1)) alive))))
       )
     *conflicts*)
    (set! *conflicts* (reverse alive)))
  ;; 3) перевороты: нестабильность < 25 → смена курса (блок) и сброс отношений
  (for-each
   (lambda (c)
     (if (and (< (table-get c "stability" 50.0) 25.0) (chance 0.002))
         (begin
           (table-set! c "coups" (+ (table-get c "coups" 0) 1))
           (table-set! c "stability" 45.0)
           (table-set! c "proxy" 0.0)
           (log! (string-append "переворот в " (table-get c "name" "") " — новый курс")))))
   *countries*))

(define (weak-target a b)
  (let ((best #f) (best-stab 30.0))
    (for-each
     (lambda (c)
       (if (and (not (eq? c a)) (not (eq? c b))
                (< (table-get c "stability" 50.0) best-stab)
                (< (table-get c "stability" 50.0) 45.0))
           (begin (set! best-stab (table-get c "stability" 50.0)) (set! best c))))
     *countries*)
    best))

;; ─────────────────────────── X-COM: игрок ───────────────────────────

(define (xcom-income!)
  ;; финансирование: страны платят за защиту; чем больше давление пришельцев и
  ;; чем выше репутация X-COM — тем больше взнос
  (let ((sum 0.0))
    (for-each
     (lambda (c)
       (let ((pay (* (/ (table-get c "gdp" 50.0) 100.0)
                     (+ 0.5 (/ (table-get c "alien" 5.0) 100.0))
                     (+ 0.5 (/ (table-get *xcom* "reputation" 50.0) 100.0)))))
         (set! sum (+ sum pay))
         (table-set! c "treasury" (- (table-get c "treasury" 0.0) pay))))
     *countries*)
    (table-set! *xcom* "income" sum)
    (table-set! *xcom* "treasury" (+ (table-get *xcom* "treasury" 0.0) sum))))

(define (xcom! what . args)
  (cond
   ;; шпионаж за страной: 40 кредитов → интел на страну
   ((eq? what 'spy)
    (let ((c (by-id (car args))) (cost 40.0))
      (if (< (table-get *xcom* "treasury" 0.0) cost) "нет средств"
          (begin
            (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) cost))
            (table-set! c "intel" (fclamp (+ (table-get c "intel" 0.0) 25.0) 0.0 100.0))
            (if (chance 0.2)
                (begin
                  (table-set! *xcom* "reputation" (- (table-get *xcom* "reputation" 50.0) 3.0))
                  (rel-add! c c 0.0)
                  (log! (string-append "X-COM: сеть в " (table-get c "name" "") " раскрыта")))
                (log! (string-append "X-COM: разведка по " (table-get c "name" ""))))
            "ок"))))
   ;; подкуп фракции: разжигаем/гасим прокси-конфликт
   ((eq? what 'fund-faction)
    (let ((c (by-id (car args))) (amt (cadr args)))
      (if (< (table-get *xcom* "treasury" 0.0) amt) "нет средств"
          (begin
            (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) amt))
            (table-set! c "stability" (fclamp (- (table-get c "stability" 50.0)
                                                 (/ amt 10.0)) 0.0 100.0))
            (log! (string-append "X-COM: финансирование фракции в " (table-get c "name" "")))
            "ок"))))
   ;; дипломатия: сблизить две страны (торговый пакт)
   ((eq? what 'trade-deal)
    (let ((a (by-id (car args))) (b (by-id (cadr args))) (cost 60.0))
      (if (< (table-get *xcom* "treasury" 0.0) cost) "нет средств"
          (begin
            (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) cost))
            (rel-add! a b 15.0)
            (treaty-set! a b 'trade)
            (log! (string-append "X-COM: торговый пакт " (table-get a "name" "")
                                 " — " (table-get b "name" "")))
            "ок"))))
   ;; заказ перехвата: платим стране за подъём готовности
   ((eq? what 'scramble)
    (let ((c (by-id (car args))) (cost 30.0))
      (if (< (table-get *xcom* "treasury" 0.0) cost) "нет средств"
          (begin
            (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) cost))
            (table-set! c "readiness" (fclamp (+ (table-get c "readiness" 60.0) 12.0) 0.0 100.0))
            "ок"))))
   ;; операция X-COM по сбитому НЛО (трофеи)
   ((eq? what 'salvage)
    (begin
      (table-set! *xcom* "salvage" (+ (table-get *xcom* "salvage" 0) (car args)))
      (table-set! *xcom* "reputation"
                  (fclamp (+ (table-get *xcom* "reputation" 50.0) 1.5) 0.0 100.0))
      "ок"))
   (else "неизвестное действие")))

;; ─────────────────────────── такт мира ───────────────────────────

(define (w-tick!)
  (set! *day* (+ *day* 1))
  (w-alien-wave!)
  (w-procurement!)
  (w-economy!)
  (w-research!)
  (w-trade!)
  (w-defense!)
  (w-diplomacy!)
  (w-espionage!)
  (w-proxy!)
  (if (= (mod *day* 30) 0) (xcom-income!))
  *day*)

;; ─────────────────────────── отчёт ───────────────────────────

(define (fmt1 x) (number->string (floor (* 10.0 (+ 0.0 x)))))
(define (fmt1s x)   ;; одна цифра после запятой как строка
  (let* ((v (+ 0.0 x)) (neg (< v 0.0)) (av (if neg (- 0.0 v) v))
         (i (floor av)) (d (floor (* 10.0 (- av i)))))
    (string-append (if neg "-" "") (number->string i) "." (number->string d))))

(define (report-line c)
  (string-append "  " (table-get c "name" "")
                 " | GDP " (fmt1s (table-get c "gdp" 0.0))
                 " | казна " (fmt1s (table-get c "treasury" 0.0))
                 " | тех " (fmt1s (table-get c "tech" 1.0))
                 " | ПВО " (fmt1s (table-get c "readiness" 0.0))
                 " | сбито " (number->string (table-get c "ufo_shot" 0)) "/"
                 (number->string (table-get c "ufo_seen" 0))
                 " | стаб " (fmt1s (table-get c "stability" 50.0))
                 " | приш " (fmt1s (table-get c "alien" 5.0))
                 " | прокси " (fmt1s (table-get c "proxy" 0.0))
                 " | торг " (number->string (floor (table-get c "trade_vol" 0.0)))))

(define (world-report)
  (display (string-append "\n=== ДЕНЬ " (number->string *day*) " | X-COM казна "
                          (fmt1s (table-get *xcom* "treasury" 0.0))
                          " доход/мес " (fmt1s (table-get *xcom* "income" 0.0))
                          " репутация " (fmt1s (table-get *xcom* "reputation" 50.0))
                          " | конфликтов " (number->string (length *conflicts*)) " ===\n"))
  (for-each (lambda (c) (display (string-append (report-line c) "\n"))) *countries*)
  (display "-- последние события --\n")
  (let ((n 0))
    (for-each (lambda (e)
                (if (< n 12) (begin (display (string-append (log->string e) "\n"))
                                    (set! n (+ n 1)))))
              *log*)))

;; ─────────────────────────── инварианты ───────────────────────────

(define (inv! name ok)
  (display (string-append (if ok "  PASS " "  FAIL ") name "\n"))
  (if ok 1 0))

(define (world-check)
  (let ((fails 0) (sum-seen 0) (sum-shot 0) (n 0))
    (display "-- инварианты --\n")
    (for-each
     (lambda (c)
       (set! sum-seen (+ sum-seen (table-get c "ufo_seen" 0)))
       (set! sum-shot (+ sum-shot (table-get c "ufo_shot" 0)))
       (if (> (table-get c "stability" 50.0) 100.0)
           (set! fails (+ fails (inv! "стабильность<=100" #f))))
       (if (> (table-get c "gdp" 0.0) 0.0) #f (set! fails (+ fails (inv! "gdp>0" #f))))
       (if (< (table-get c "alien" 0.0) 0.0)
           (set! fails (+ fails (inv! "давление>=0" #f))))
       (set! n n))
     *countries*)
    (set! fails (+ fails (inv! "сбито <= замечено" (<= sum-shot sum-seen))))
    (set! fails (+ fails (inv! "НЛО замечены вообще" (> sum-seen 0))))
    (set! fails (+ fails (inv! "страны сбивают сами" (> sum-shot 0))))
    (set! fails (+ fails (inv! "лог ограничен" (<= (length *log*) *log-max*))))
    (set! fails (+ fails (inv! "конфликты <= 6" (<= (length *conflicts*) 6))))
    ;; отношения в диапазоне + симметричность договоров
    (let ((rel-ok #t))
      (for-each
       (lambda (a)
         (for-each
          (lambda (b)
            (if (< (table-get a "i" 0) (table-get b "i" 0))
                (let ((r (rel a b)))
                  (if (or (> r 100.0) (< r -100.0)) (set! rel-ok #f))
                  (if (not (eq? (treaty a b) (treaty b a))) (set! rel-ok #f)))))
          *countries*))
       *countries*)
      (set! fails (+ fails (inv! "отношения в [-100,100] и договоры симметричны" rel-ok))))
    ;; NaN-щит
    (let ((nan-ok #t))
      (for-each
       (lambda (c)
         (let ((v (table-get c "gdp" 0.0)))
           (if (not (= v v)) (set! nan-ok #f))
           (if (not (= (table-get c "treasury" 0.0) (table-get c "treasury" 0.0)))
               (set! nan-ok #f))))
       *countries*)
      (set! fails (+ fails (inv! "нет NaN в экономике" nan-ok))))
    fails))

;; контрольная сумма мира — для проверки детерминизма между прогонами
(define (world-hash)
  (let ((acc 0))
    (for-each
     (lambda (c)
       (set! acc (+ acc
                    (hash-int (table-get c "i" 0)
                              (floor (table-get c "gdp" 0.0))
                              (table-get c "ufo_seen" 0)
                              (table-get c "ufo_shot" 0))
                    (floor (table-get c "stability" 50.0))
                    (table-get c "coups" 0))))
     *countries*)
    (mod acc 1000000007)))
