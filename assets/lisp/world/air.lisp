;; air.lisp — ПЕРЕХВАТ И ДОГФАЙТ (crafts.rul / craftWeapons.rul / ufos.rul)
;;
;; X-COM впервые имеет собственные перехватчики: игрок отправляет крафт на НЛО,
;; бой идёт по тактам — сближение, залпы, ответный огонь, отход.
;; Данные: STR_INTERCEPTOR (прочность 100, скорость 2100, 2 слота),
;; STR_AVALANCHE (урон 100, дальность 60, точность 80), STR_STINGRAY (70/30/70).
;; Детерминизм: всё через random-int с общим seed, порядок обхода фиксирован.

(define *crafts* (make-table))     ;; idx → (type hp fuel state days)
(define *intercepts* '())          ;; список таблиц: бой крафт↔НЛО
(define *craft-serial* 0)

(define (craft-def id)
  (let ((out #f))
    (for-each (lambda (c) (if (and (not out) (string=? (nth c 0) id)) (set! out c))) *ox-crafts*)
    out))

(define (craft-weapon-def id)
  (let ((out #f))
    (for-each (lambda (w) (if (and (not out) (string=? (nth w 0) id)) (set! out w)))
              *ox-craft-weapons*)
    out))

(define (craft-add! type)
  (let* ((d (craft-def type))
         (hp (if d (nth d 2) 100))
         (fuel (if d (nth d 1) 1000))
         (t (make-table)))
    (table-set! t "type" type)
    (table-set! t "hp" hp)
    (table-set! t "hp-max" hp)
    (table-set! t "fuel" fuel)
    (table-set! t "state" "ready")
    (table-set! t "days" 0)
    (table-set! t "weapon" "STR_AVALANCHE")
    (table-set! *crafts* *craft-serial* t)
    (set! *craft-serial* (+ *craft-serial* 1))
    *craft-serial*))

(define (craft-index->table)
  (let ((out '()))
    (for-each (lambda (i) (set! out (cons (list i (table-get *crafts* i #f)) out)))
              (table-keys *crafts*))
    (reverse out)))

(define (craft-ready)
  ;; первый готовый крафт (не в бою и не на ремонте)
  (let ((out #f))
    (for-each (lambda (pair)
                (let ((i (car pair)) (c (cadr pair)))
                  (if (and (not out) c (string=? (table-get c "state" "ready") "ready"))
                      (set! out (list i c)))))
              (craft-index->table))
    out))

(define (craft-count)
  ;; уничтоженные крафты не считаются
  (let ((n 0))
    (for-each (lambda (pair)
                (let ((c (cadr pair)))
                  (if (and c (not (string=? (table-get c "state" "ready") "destroyed")))
                      (set! n (+ n 1)))))
              (craft-index->table))
    n))

(define (craft-buy!)
  (let ((d (craft-def "STR_INTERCEPTOR"))
        (price 600.0))     ;; k$ (600 000 в crafts.rul)
    (if (< (table-get *xcom* "treasury" 0.0) price)
        "НЕТ СРЕДСТВ"
        (begin
          (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) price))
          (craft-add! "STR_INTERCEPTOR")
          (log! "куплен перехватчик")
          "ОК"))))

(define (air-init!)
  (set! *crafts* (make-table))
  (set! *intercepts* '())
  (set! *craft-serial* 0)
  (craft-add! "STR_INTERCEPTOR")
  (craft-count))

;; ——— запуск перехвата ———
(define (intercept-start! ufo)
  (let ((ready (craft-ready)))
    (if (not ready) "НЕТ ГОТОВОГО КРАФТА"
        (let ((idx (car ready)) (c (cadr ready)))
          (if (intercept-of ufo) "УЖЕ ПЕРЕХВАЧЕН"
              (let ((e (make-table)))
                (table-set! c "state" "engaged")
                (table-set! e "craft" idx)
                (table-set! e "ufo" ufo)
                (table-set! e "dist" 55)          ;; сближение начинается с 55
                (table-set! e "reload" 0)
                (table-set! e "ufo-reload" 10)
                (table-set! e "ufo-hp" (nth ufo 3))
                (table-set! e "ticks" 0)
                (table-set! e "key" (ufo-key ufo))
                (set! *intercepts* (cons e *intercepts*))
                (log! "перехват начат")
                "ОК"))))))

(define (ufo-key ufo)
  ;; ключ НЛО: тип + координаты (eq? на таблицах/списках в движке не работает)
  (string-append (nth ufo 0) ":" (number->string (floor (nth ufo 6)))
                 ":" (number->string (floor (nth ufo 7)))))

(define (intercept-of ufo)
  (let ((key (ufo-key ufo)) (found #f))
    (for-each (lambda (e)
                (if (and (not found) (string=? (table-get e "key" "") key))
                    (set! found e)))
              *intercepts*)
    found))

(define (intercept-stop! e result)
  ;; завершение боя: состояние крафта, снятие НЛО при победе
  (let ((c (table-get *crafts* (table-get e "craft" 0) #f))
        (ufo (table-get e "ufo" #f)))
    (if c
        (begin
          (if (< (table-get c "hp" 0) (table-get c "hp-max" 1))
              (begin
                (table-set! c "state" "repair")
                (table-set! c "days" 8))          ;; 8 дней ремонта
              (table-set! c "state" "ready"))
          (table-set! c "fuel" (- (table-get c "fuel" 1000) 120))))
    (cond
     ((string=? result "shot-down")
      (set! *ufos* (remove-ufo ufo))
      (table-set! *xcom* "score" (+ (table-get *xcom* "score" 0) 40))
      (if (and ufo (nth ufo 1)) #t #f)
      (if ufo (site-add! "crash" ufo (nth (nth ufo 2) 0) (nth ufo 1) 80 6))
      (log! "НЛО СБИТ ПЕРЕХВАТЧИКОМ X-COM"))
     ((string=? result "escaped") (log! "НЛО ушёл от перехвата"))
     ((string=? result "lost")
      (if c (table-set! c "state" "destroyed"))
      (log! "ПЕРЕХВАТЧИК СБИТ"))
     (else #f))
    (table-set! e "done" #t)
    (intercepts-clean!)
    #t))

(define (remove-ufo ufo)
  ;; убираем НЛО по ключу (координаты + тип), не через eq?
  (let ((key (ufo-key ufo)) (out '()) (hit #f))
    (for-each (lambda (u)
                (if (and (not hit) (string=? (ufo-key u) key))
                    (set! hit #t)
                    (set! out (cons u out))))
              *ufos*)
    (reverse out)))

(define (intercepts-clean!)
  (let ((out '()))
    (for-each (lambda (e) (if (not (table-get e "done" #f)) (set! out (cons e out))))
              *intercepts*)
    (set! *intercepts* (reverse out))))

(define (craft-repair-step!)
  ;; ремонт: дни уменьшаются, готовность возвращается
  (for-each (lambda (pair)
              (let ((c (cadr pair)))
                (if (and c (string=? (table-get c "state" "ready") "repair"))
                    (let ((d (- (table-get c "days" 0) 1)))
                      (table-set! c "days" d)
                      (if (<= d 0)
                          (begin
                            (table-set! c "state" "ready")
                            (table-set! c "hp" (table-get c "hp-max" 100))
                            (log! "перехватчик отремонтирован")))))))
            (craft-index->table)))

(define (dogfight-step!)
  ;; один такт мира: сближение и залпы по всем перехватам
  (intercepts-clean!)
  (for-each
   (lambda (e)
     (let* ((idx (table-get e "craft" 0))
            (c (table-get *crafts* idx #f))
            (ufo (table-get e "ufo" #f)))
       (if (or (not c) (not ufo))
           (begin (table-set! e "done" #t) (intercepts-clean!))
           (let* ((cd (craft-def (table-get c "type" "")))
                  (spd (if cd (nth cd 3) 2100))
                  (ufo-spd (nth (nth ufo 0) 2))   ;; скорость НЛО из его типа
                  (uw (craft-weapon-def (table-get c "weapon" "STR_AVALANCHE")))
                  (udmg (if uw (nth uw 1) 100))
                  (urange (if uw (nth uw 2) 60))
                  (uacc (if uw (nth uw 3) 80))
                  (closing (max 1 (floor (/ (- spd ufo-spd) 120)))))
             (table-set! e "ticks" (+ (table-get e "ticks" 0) 1))
             (table-set! e "dist" (max 0 (- (table-get e "dist" 55) closing)))
             ;; залп X-COM
             (let ((reload (table-get e "reload" 0)))
               (if (and (<= (table-get e "dist" 0) urange) (<= reload 0))
                   (begin
                     (table-set! e "reload" 20)
                     (if (< (random-int 1 100) uacc)
                         (table-set! e "ufo-hp" (- (table-get e "ufo-hp" 1) udmg))))
                   (table-set! e "reload" (max 0 (- reload 1)))))
             ;; ответный огонь НЛО
             (if (<= (table-get e "ufo-reload" 0) 0)
                 (begin
                   (table-set! e "ufo-reload" 12)
                   (if (< (random-int 1 100) 45)
                       (table-set! c "hp" (- (table-get c "hp" 1) 12))))
                 (table-set! e "ufo-reload" (- (table-get e "ufo-reload" 1) 1)))
             (cond
              ((<= (table-get e "ufo-hp" 0) 0) (intercept-stop! e "shot-down"))
              ((<= (table-get c "hp" 0) 0) (intercept-stop! e "lost"))
              ((>= (table-get e "ticks" 0) 600) (intercept-stop! e "escaped"))
              (else #f))))))
   *intercepts*)
  (length *intercepts*))
