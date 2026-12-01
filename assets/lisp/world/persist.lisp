;; persist.lisp — СОХРАНЕНИЕ И ЗАГРУЗКА мира X-COM
;;
;; Движок умеет (save-table t путь) / (load-table t путь): JSON, только строки,
;; числа, булевы и вложенные таблицы (списки — нет). Поэтому состояние
;; раскладывается во вложенные таблицы с числовыми ключами "0", "1", ...
;;
;; Сохраняется: день, волна, страны, отношения, договоры, НЛО, конфликты,
;; агентства, база, ростер, склад, очередь производства, X-COM, открытые темы.
;; Проверка — roundtrip: (w-save) → изменения → (w-load) → тот же world-hash.

(define *save-version* 1)
(define (nkey i) (number->string i))

;; ——— список скалярных полей (чтобы не тащить вложенные структуры) ———
(define *c-fields*
  (list "funding" "satisfaction" "activityXcom" "activityAlien" "treasury" "gdp"
        "prod" "stock" "labs" "tech" "rp" "interceptors" "readiness" "radar"
        "stability" "alien" "spies" "intel" "proxy" "ufoSeen" "ufoShot"
        "tradeVol" "coups" "pacted"))

(define (put-scalars dst src fields)
  (for-each (lambda (f) (table-set! dst f (table-get src f 0))) fields)
  dst)

(define (get-scalars dst src fields)
  (for-each (lambda (f) (table-set! dst f (table-get src f (table-get dst f 0)))) fields)
  dst)

(define (w-save path)
  (let ((root (make-table)))
    (table-set! root "version" *save-version*)
    (table-set! root "day" *day*)
    (table-set! root "wave" *wave*)
    (table-set! root "seed" (if (defined? '*seed*) *seed* 0))
    (let ((st (make-table)))
      (for-each (lambda (k) (table-set! st k (table-get *stats* k 0))) (table-keys *stats*))
      (table-set! root "stats" st))
    ;; X-COM целиком (все значения скалярные или таблица done)
    (let ((x (make-table)))
      (for-each (lambda (k) (table-set! x k (table-get *xcom* k 0))) (table-keys *xcom*))
      (table-set! root "xcom" x))
    ;; страны
    (let ((cs (make-table)))
      (for-each (lambda (c)
                  (let ((d (make-table)))
                    (table-set! d "id" (table-get c "id" ""))
                    (put-scalars d c *c-fields*)
                    (table-set! cs (table-get c "id" "") d)))
                *countries*)
      (table-set! root "countries" cs))
    ;; отношения и договоры
    (let ((rel (make-table)) (tr (make-table)))
      (for-each (lambda (k) (table-set! rel k (table-get *relations* k 0.0))) (table-keys *relations*))
      (for-each (lambda (k) (table-set! tr k (symbol->string (table-get *treaties* k 'none))))
                (table-keys *treaties*))
      (table-set! root "relations" rel)
      (table-set! root "treaties" tr))
    ;; НЛО (по id региона и миссии, без самих таблиц)
    (let ((us (make-table)) (i 0))
      (for-each (lambda (u)
                  (let ((d (make-table)))
                    (table-set! d "ufo" (nth (nth u 0) 0))
                    (table-set! d "region" (table-get (nth u 1) "id" ""))
                    (table-set! d "mission" (nth (nth u 2) 0))
                    (table-set! d "damage" (nth u 3))
                    (table-set! d "points" (nth u 4))
                    (table-set! d "ttl" (nth u 5))
                    (table-set! d "lon" (nth u 6))
                    (table-set! d "lat" (nth u 7))
                    (table-set! us (nkey i) d))
                  (set! i (+ i 1)))
                *ufos*)
      (table-set! us "n" i)
      (table-set! root "ufos" us))
    ;; конфликты
    (let ((cs (make-table)) (i 0))
      (for-each (lambda (k)
                  (let ((d (make-table)))
                    (table-set! d "patron" (table-get (car k) "id" ""))
                    (table-set! d "client" (table-get (cadr k) "id" ""))
                    (table-set! d "rival" (table-get (caddr k) "id" ""))
                    (table-set! d "age" (nth k 3))
                    (table-set! cs (nkey i) d))
                  (set! i (+ i 1)))
                *conflicts*)
      (table-set! cs "n" i)
      (table-set! root "conflicts" cs))
    ;; агентства
    (let ((as (make-table)) (i 0))
      (each-agency (lambda (a)
                     (let ((d (make-table)))
                       (put-scalars d a (list "treasury" "score" "intercepts" "salvage"
                                              "share" "research"))
                       (table-set! d "name" (table-get a "name" ""))
                       (table-set! as (nkey i) d))
                     (set! i (+ i 1))))
      (table-set! root "agencies" as))
    ;; база
    (let ((bs (make-table)) (i 0))
      (while (< i (* *base-w* *base-h*))
        (let ((cell (base-cell i)))
          (if cell
              (let ((d (make-table)))
                (table-set! d "id" (nth cell 0))
                (table-set! d "days" (nth cell 1))
                (table-set! d "anchor" (nth cell 2))
                (table-set! bs (nkey i) d))))
        (set! i (+ i 1)))
      (table-set! bs "n" (* *base-w* *base-h*))
      (table-set! root "base" bs))
    ;; ростер
    (let ((rs (make-table)) (i 0))
      (each-soldier
       (lambda (s)
         (let ((d (make-table)))
           (put-scalars d s (list "tu" "health" "firing" "reactions" "missions" "kills"))
           (table-set! d "name" (table-get s "name" ""))
           (table-set! d "rank" (table-get s "rank" ""))
           (table-set! d "alive" (table-get s "alive" #t))
           (table-set! rs (nkey i) d))
         (set! i (+ i 1))))
      (table-set! rs "n" i)
      (table-set! root "roster" rs))
    ;; склад и очередь
    (let ((st (make-table)))
      (for-each (lambda (k) (table-set! st k (table-get *stores* k 0))) (table-keys *stores*))
      (table-set! root "stores" st))
    (let ((qs (make-table)) (i 0))
      (for-each (lambda (job)
                  (let ((d (make-table)))
                    (table-set! d "id" (nth job 0))
                    (table-set! d "days" (nth job 1))
                    (table-set! d "qty" (nth job 2))
                    (table-set! qs (nkey i) d))
                  (set! i (+ i 1)))
                *m-queue*)
      (table-set! qs "n" i)
      (table-set! root "queue" qs))
    ;; сайты (крушения, посадки, террор)
    (let ((ss (make-table)) (i 0))
      (for-each (lambda (st)
                  (let ((d (make-table)))
                    (table-set! d "kind" (nth st 0))
                    (table-set! d "ufo" (nth st 1))
                    (table-set! d "mission" (nth st 2))
                    (table-set! d "lon" (nth st 3))
                    (table-set! d "lat" (nth st 4))
                    (table-set! d "ttl" (nth st 5))
                    (table-set! d "points" (nth st 6))
                    (table-set! d "region" (nth st 7))
                    (table-set! ss (nkey i) d))
                  (set! i (+ i 1)))
                *sites*)
      (table-set! ss "n" i)
      (table-set! root "sites" ss))
    ;; крафты (перехватчики)
    (let ((cs (make-table)))
      (for-each (lambda (pair)
                  (let ((d (make-table)) (c (cadr pair)))
                    (put-scalars d c (list "hp" "hp-max" "fuel" "days"))
                    (table-set! d "type" (table-get c "type" ""))
                    (table-set! d "state" (table-get c "state" "ready"))
                    (table-set! d "weapon" (table-get c "weapon" "STR_AVALANCHE"))
                    (table-set! cs (nkey (car pair)) d)))
                (craft-index->table))
      (table-set! cs "n" *craft-serial*)
      (table-set! root "crafts" cs))
    (let ((ok (save-table root path)))
      (if ok
          (begin (log! (string-append "сохранение: " path))
                 "ОК")
          "БРАУЗЕР: СОХРАНЕНИЕ НЕДОСТУПНО"))))

(define (w-load path)
  (let ((root (make-table)))
    (if (not (load-table root path))
        "НЕТ ФАЙЛА"
        (begin
          (set! *day* (table-get root "day" 0))
          (set! *wave* (table-get root "wave" 1.0))
          ;; X-COM
          (let ((x (table-get root "xcom" #f)))
            (if x (for-each (lambda (k)
                              (let ((v (table-get x k #f)))
                                (if v (table-set! *xcom* k v))))
                            (table-keys x))))
          ;; счётчики мира
          (let ((st (table-get root "stats" #f)))
            (if st
                (begin
                  (set! *stats* (make-table))
                  (for-each (lambda (k) (table-set! *stats* k (table-get st k 0))) (table-keys st)))))
          ;; страны
          (let ((cs (table-get root "countries" #f)))
            (if cs
                (for-each
                 (lambda (id)
                   (let ((src (table-get cs id #f)) (c (cid id)))
                     (if (and src c) (get-scalars c src *c-fields*))))
                 (table-keys cs))))
          ;; отношения и договоры
          (let ((rel (table-get root "relations" #f)))
            (if rel
                (for-each (lambda (k) (table-set! *relations* (string->number k) (table-get rel k 0.0)))
                          (table-keys rel))))
          (let ((tr (table-get root "treaties" #f)))
            (if tr
                (for-each (lambda (k) (table-set! *treaties* (string->number k)
                                                  (string->symbol (table-get tr k "none"))))
                          (table-keys tr))))
          ;; НЛО
          (let ((us (table-get root "ufos" #f)))
            (if us
                (let ((n (table-get us "n" 0)) (i 0) (acc '()))
                  (while (< i n)
                    (let* ((d (table-get us (nkey i) #f))
                           (ufo (if d (ufo-def (table-get d "ufo" "")) #f))
                           (region (if d (table-get *reg-by-id* (table-get d "region" "") #f) #f))
                           (mission (if d (mission-def (table-get d "mission" "")) #f)))
                      (if (and d ufo region mission)
                          (set! acc (cons (list ufo region mission
                                                (table-get d "damage" 0)
                                                (table-get d "points" 0)
                                                (table-get d "ttl" 1)
                                                (table-get d "lon" 0.0)
                                                (table-get d "lat" 0.0))
                                          acc))))
                    (set! i (+ i 1)))
                  (set! *ufos* (reverse acc)))))
          ;; конфликты
          (let ((cs (table-get root "conflicts" #f)))
            (if cs
                (let ((n (table-get cs "n" 0)) (i 0) (acc '()))
                  (while (< i n)
                    (let ((d (table-get cs (nkey i) #f)))
                      (if d
                          (let ((p (cid (table-get d "patron" "")))
                                (cl (cid (table-get d "client" "")))
                                (r (cid (table-get d "rival" ""))))
                            (if (and p cl r)
                                (set! acc (cons (list p cl r (table-get d "age" 0)) acc))))))
                    (set! i (+ i 1)))
                  (set! *conflicts* (reverse acc)))))
          ;; агентства
          (let ((as (table-get root "agencies" #f)))
            (if as
                (let ((i 0))
                  (each-agency
                   (lambda (a)
                     (let ((d (table-get as (nkey i) #f)))
                       (if d
                           (begin
                             (get-scalars a d (list "treasury" "score" "intercepts"
                                                    "salvage" "share" "research"))
                             (table-set! a "name" (table-get d "name" (table-get a "name" "")))))
                       (set! i (+ i 1)))))))
          ;; база
          (let ((bs (table-get root "base" #f)))
            (if bs
                (begin
                  (set! *base* (make-table))
                  (let ((n (table-get bs "n" 0)) (i 0))
                    (while (< i n)
                      (let ((d (table-get bs (nkey i) #f)))
                        (if d
                            (table-set! *base* i (list (table-get d "id" "")
                                                       (table-get d "days" 0)
                                                       (table-get d "anchor" 0)))))
                      (set! i (+ i 1))))
                  (base-stats!))))
          ;; ростер
          (let ((rs (table-get root "roster" #f)))
            (if rs
                (let ((n (table-get rs "n" 0)) (i 0) (acc '()))
                  (while (< i n)
                    (let ((d (table-get rs (nkey i) #f)))
                      (if d
                          (let ((s (make-table)))
                            (table-set! s "name" (table-get d "name" "БОЕЦ"))
                            (table-set! s "rank" (table-get d "rank" "РОКИ"))
                            (table-set! s "alive" (table-get d "alive" #t))
                            (put-scalars s d (list "tu" "health" "firing" "reactions"
                                                   "missions" "kills"))
                            (set! acc (cons s acc)))))
                    (set! i (+ i 1)))
                  (set! *roster* (reverse acc)))))
          ;; склад и очередь
          (let ((st (table-get root "stores" #f)))
            (if st
                (begin
                  (set! *stores* (make-table))
                  (for-each (lambda (k) (table-set! *stores* k (table-get st k 0))) (table-keys st)))))
          (let ((qs (table-get root "queue" #f)))
            (if qs
                (let ((n (table-get qs "n" 0)) (i 0) (acc '()))
                  (while (< i n)
                    (let ((d (table-get qs (nkey i) #f)))
                      (if d (set! acc (cons (list (table-get d "id" "")
                                                  (table-get d "days" 1)
                                                  (table-get d "qty" 1)) acc))))
                    (set! i (+ i 1)))
                  (set! *m-queue* (reverse acc)))))
          ;; сайты
          (let ((ss (table-get root "sites" #f)))
            (if ss
                (let ((n (table-get ss "n" 0)) (i 0) (acc '()))
                  (while (< i n)
                    (let ((d (table-get ss (nkey i) #f)))
                      (if d
                          (set! acc (cons (list (table-get d "kind" "crash")
                                                (table-get d "ufo" "")
                                                (table-get d "mission" "")
                                                (table-get d "lon" 0.0)
                                                (table-get d "lat" 0.0)
                                                (table-get d "ttl" 1)
                                                (table-get d "points" 40)
                                                (table-get d "region" ""))
                                          acc))))
                    (set! i (+ i 1)))
                  (set! *sites* (reverse acc)))))
          ;; крафты
          (let ((cs (table-get root "crafts" #f)))
            (if cs
                (begin
                  (set! *crafts* (make-table))
                  (set! *craft-serial* (table-get cs "n" 0))
                  (let ((i 0))
                    (while (< i *craft-serial*)
                      (let ((d (table-get cs (nkey i) #f)))
                        (if d
                            (let ((c (make-table)))
                              (table-set! c "type" (table-get d "type" "STR_INTERCEPTOR"))
                              (table-set! c "state" (table-get d "state" "ready"))
                              (table-set! c "weapon" (table-get d "weapon" "STR_AVALANCHE"))
                              (put-scalars c d (list "hp" "hp-max" "fuel" "days"))
                              (table-set! *crafts* i c))))
                      (set! i (+ i 1))))
                  (set! *intercepts* '()))))
          (log! (string-append "загрузка: " path))
          "ОК")))))