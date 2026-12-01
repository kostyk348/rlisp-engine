;; roster.lisp — СОЛДАТЫ X-COM (найм, опыт, звания) на данных soldiers.rul
;;
;; Из OpenXcom: цена найма 40k, жалование 20k/мес, диапазоны характеристик
;; (tu 50–60, health 25–40, firing 40–70, reactions 30–60).
;; Своё: опыт за бои, звания по числу миссий, влияние на тактический бой.

(define *roster* '())
(define *r-sel* 0)
(define *soldier-cost* 40.0)     ;; k$ (40 000 в данных)
(define *soldier-salary* 20.0)   ;; k$/мес

;; ——— оружие из items.rul: (id точность TU патрон урон ёмкость) ———
(define (weapon-def id)
  (let ((out #f))
    (for-each (lambda (w) (if (and (not out) (string=? (nth w 0) id)) (set! out w))) *ox-weapons*)
    out))

(define (weapon-in-research? id)
  (let ((rid (if (>= (string-length id) 4) (cut-str-off id 4) id)) (found #f))
    (for-each (lambda (r) (if (string=? (nth r 0) rid) (set! found #t))) *ox-research*)
    found))
(define (cut-str-off s n)
  (let ((out "") (i n) (len (string-length s)))
    (while (< i len) (set! out (string-append out (string-at s i))) (set! i (+ i 1)))
    out))

(define (in-list? x lst)
  (let ((found #f))
    (for-each (lambda (e) (if (string=? e x) (set! found #t))) lst)
    found))

(define (weapon-available? id)
  ;; стартовое оружие доступно сразу; лазер/плазма — по исследованию
  (let ((start (list "STR_PISTOL" "STR_RIFLE" "STR_HEAVY_CANNON" "STR_AUTO_CANNON")))
    (if (in-list? id start) #t
        (let ((rid (if (>= (string-length id) 4) (cut-str-off id 4) id)))
          (or (table-has? (table-get *xcom* "done") rid)
              (not (weapon-in-research? id)))))))

(define (roster-weapons)
  ;; доступное бойцам оружие: только человеческое (STR_*), не оружие пришельцев
  (let ((out '()))
    (for-each (lambda (w)
                (let ((id (nth w 0)))
                  (if (and (weapon-available? id) (>= (string-length id) 4)
                           (string=? (cut-str id 4) "STR_"))
                      (set! out (cons id out)))))
              *ox-weapons*)
    (reverse out)))

(define (soldier-cycle-weapon! sol)
  (let* ((all (roster-weapons))
         (cur (table-get sol "weapon" "STR_RIFLE"))
         (nxt #f) (seen #f))
    (for-each (lambda (id)
                (if (and (not nxt) seen (not (string=? id cur))) (set! nxt id)))
              all)
    ;; если текущего нет в списке — берём первый
    (if (not nxt)
        (set! nxt (car all)))
    (table-set! sol "weapon" nxt)
    nxt))

(define (armor-def id)
  (let ((out #f))
    (for-each (lambda (a) (if (and (not out) (string=? (nth a 0) id)) (set! out a))) *ox-armors*)
    out))

(define (armor-front id)
  (let ((a (armor-def id))) (if a (nth a 1) 12)))

(define (soldier-new name i)
  (let ((s (make-table)))
    (table-set! s "name" name)
    (table-set! s "tu" (+ 50 (random-int 0 10)))
    (table-set! s "health" (+ 25 (random-int 0 15)))
    (table-set! s "firing" (+ 40 (random-int 0 30)))
    (table-set! s "reactions" (+ 30 (random-int 0 30)))
    (table-set! s "missions" 0)
    (table-set! s "kills" 0)
    (table-set! s "rank" "РОКИ")
    (table-set! s "weapon" "STR_RIFLE")
    (table-set! s "armor" "STR_NONE_UC")
    (table-set! s "wounded" 0)
    (table-set! s "alive" #t)
    s))

(define (roster-init!)
  (set! *roster* '())
  (set! *r-sel* 0)
  (let ((i 0))
    (while (< i 6)
      (set! *roster* (cons (soldier-new (string-append "БОЕЦ-" (number->string (+ i 1))) i) *roster*))
      (set! i (+ i 1))))
  (set! *roster* (reverse *roster*))
  (length *roster*))

(define (each-soldier f)
  (for-each f *roster*))

(define (roster-hire!)
  (if (< (table-get *xcom* "treasury" 0.0) *soldier-cost*) "НЕТ СРЕДСТВ"
      (begin
        (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) *soldier-cost*))
        (let ((n (+ 1 (length *roster*))))
          (set! *roster* (append *roster* (list (soldier-new
                                                 (string-append "БОЕЦ-" (number->string n))
                                                 n))))
          (log! (string-append "нанят БОЕЦ-" (number->string n)))
          "ОК"))))

(define (roster-salary!) (* (+ 0.0 (length *roster*)) *soldier-salary*))

(define (rank-for missions)
  (cond ((>= missions 20) "ПОЛКОВНИК")
        ((>= missions 10) "КАПИТАН")
        ((>= missions 5) "СЕРЖАНТ")
        ((>= missions 1) "РЯДОВОЙ")
        (else "РОКИ")))

(define (roster-mark-wounded!)
  ;; ранения: боец, потерявший больше трети HP, выбывает на 3–12 дней
  (each-soldier
   (lambda (s)
     (if (and (table-get s "alive" #f) (table-get s "last-hp" #f))
         (let* ((hp (table-get s "last-hp" 0))
                (hmax (table-get s "health" 30))
                (lost (- hmax hp)))
           (if (> lost (floor (/ hmax 3)))
               (table-set! s "wounded" (max 3 (min 12 (+ 3 (floor (/ lost 4)))))))))))
  #t)

(define (roster-after-battle! kills alive-count)
  ;; выжившие получают миссию и опыт: стрельба растёт от убийств,
  ;; здоровье — каждую третью миссию (кап 60)
  (let ((i 0))
    (each-soldier
     (lambda (s)
       (if (and (< i alive-count) (table-get s "alive" #f))
           (begin
             (table-set! s "missions" (+ (table-get s "missions" 0) 1))
             (table-set! s "rank" (rank-for (table-get s "missions" 0)))
             (if (< i kills)
                 (begin
                   (table-set! s "kills" (+ (table-get s "kills" 0) 1))
                   (if (< (table-get s "firing" 40) 120)
                       (table-set! s "firing" (+ (table-get s "firing" 40) 1)))))
             (if (= (mod (table-get s "missions" 0) 3) 0)
                 (table-set! s "health" (min 60 (+ (table-get s "health" 25) 1))))))
       (set! i (+ i 1))))
    #t))

(define (roster-ready)
  ;; первые четыре живых и нераненых бойца — в бой
  (let ((out '()) (n 0))
    (each-soldier (lambda (s)
                    (if (and (< n 4) (table-get s "alive" #f)
                             (<= (table-get s "wounded" 0) 0))
                        (begin (set! out (cons s out)) (set! n (+ n 1))))))
    (reverse out)))

(define (roster-wound-step!)
  ;; лечение: дни уменьшаются каждый день мира
  (each-soldier (lambda (s)
                  (let ((w (table-get s "wounded" 0)))
                    (if (> w 0) (table-set! s "wounded" (- w 1))))))
  #t)

(define (roster-wounded-count)
  (let ((n 0))
    (each-soldier (lambda (s) (if (> (table-get s "wounded" 0) 0) (set! n (+ n 1)))))
    n))
