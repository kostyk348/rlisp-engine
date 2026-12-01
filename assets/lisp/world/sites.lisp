;; sites.lisp — МЕСТА МИССИЙ НА КАРТЕ (крушения, приземления, террор)
;;
;; OpenXcom: сбитый НЛО оставляет место крушения, приземлившийся — точку штурма,
;; террор-корабль — город под ударом. Игрок вылетает на тактический бой.
;; Здесь это отдельный слой поверх живого мира: сайт живёт ограниченное время,
;; победа даёт трофеи и очки, поражение оставляет сайт (можно повторить).

(define *sites* '())        ;; (kind ufo-id mission-id lon lat ttl points region-id)
(define *site-sel* -1)

(define (site-add! kind ufo mission region points ttl)
  (set! *sites*
        (append *sites*
                (list (list kind (nth (nth ufo 0) 0) mission
                            (nth ufo 6) (nth ufo 7) ttl points
                            (table-get region "id" "")))))
  (log! (string-append "САЙТ: " (site-title kind) " (" (nth (nth ufo 0) 0) ")"))
  (length *sites*))

(define (site-title kind)
  (cond ((string=? kind "alien_base") "БАЗА ПРИШЕЛЬЦЕВ")
        ((string=? kind "crash") "КРУШЕНИЕ")
        ((string=? kind "terror") "ТЕРРОР")
        ((string=? kind "landed") "ПОСАДКА")
        (else "ЦЕЛЬ")))

(define (site-at mx my)
  (let ((i 0) (best -1) (bd 81))
    (for-each (lambda (s)
                (let ((dx (- mx (lon->x (nth s 3))))
                      (dy (- my (lat->y (nth s 4))))
                      (d (+ (* dx dx) (* dy dy))))
                  (if (< d bd) (begin (set! bd d) (set! best i))))
                (set! i (+ i 1)))
              *sites*)
    best))

(define (site-selected)
  (if (and (>= *site-sel* 0) (< *site-sel* (length *sites*)))
      (nth *sites* *site-sel*)
      #f))

(define (site-step!)
  ;; сайты живут ограниченное время: истёк — пришельцы замели следы
  (let ((out '()))
    (for-each (lambda (s)
                (let ((t (if (>= (nth s 5) 1000) 9999 (- (nth s 5) 1))))
                  (if (<= t 0)
                      (begin
                        (stat-add! "sites_expired" 1)
                        (log! (string-append (site-title (nth s 0)) ": следы замели")))
                      (set! out (cons (list (nth s 0) (nth s 1) (nth s 2) (nth s 3) (nth s 4)
                                            t (nth s 6) (nth s 7))
                                      out)))))
              *sites*)
    (set! *sites* (reverse out))
    (length *sites*)))

(define (site-remove! s)
  (let ((key (string-append (nth s 0) ":" (number->string (floor (nth s 3)))
                            ":" (number->string (floor (nth s 4)))))
        (out '()) (hit #f))
    (for-each (lambda (x)
                (let ((k (string-append (nth x 0) ":" (number->string (floor (nth x 3)))
                                        ":" (number->string (floor (nth x 4))))))
                  (if (and (not hit) (string=? k key))
                      (set! hit #t)
                      (set! out (cons x out)))))
              *sites*)
    (set! *sites* (reverse out))
    (set! *site-sel* -1)
    #t))

(define (site-count) (length *sites*))

(define (site-aliens s)
  ;; сколько пришельцев на объекте: террор/посадка крупнее крушения
  (cond ((string=? (nth s 0) "alien_base") 6)
        ((string=? (nth s 0) "terror") 5)
        ((string=? (nth s 0) "landed") 4)
        (else 3)))

(define (site-resolve! s won)
  ;; итог вылета: трофеи, очки, устранение сайта
  (if won
      (begin
        (table-set! *xcom* "score" (+ (table-get *xcom* "score" 0) (nth s 6)))
        (table-set! *xcom* "salvage" (+ (table-get *xcom* "salvage" 0) 1))
        (table-set! *xcom* "rp" (+ (table-get *xcom* "rp" 0) 12))
        (site-remove! s)
        (log! (string-append (site-title (nth s 0)) ": УСПЕХ +"
                             (number->string (nth s 6)) " очков, трофеи")))
      (begin
        (table-set! *xcom* "score" (- (table-get *xcom* "score" 0) 20))
        (log! (string-append (site-title (nth s 0)) ": ПРОВАЛ (сайт остался)"))))
  won)
