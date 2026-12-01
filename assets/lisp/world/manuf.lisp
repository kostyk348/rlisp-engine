;; manuf.lisp — ПРОИЗВОДСТВО и UFOpaedia на данных OpenXcom
;;
;; Данные: manufacture.rul (35 изделий: цена, время, место, требования, нужные предметы)
;; и Language/en-US.yml (76 статей UFOpaedia к исследованным темам).
;; Своё: очередь, оплата, дни, склад готовой продукции.
;;
;; Требования производства — это темы исследований: пока тема не открыта, изделие недоступно.

(define *mtab* (make-table))
(define *mids* '())
(define *m-queue* '())          ;; ((id дней осталось количество) ...)
(define *m-sel* 0)
(define *stores* (make-table))  ;; id -> количество на складе

(define (manuf-def id) (table-get *mtab* id #f))
(define (manuf-cost id) (let ((d (manuf-def id))) (if d (nth d 1) 0)))
(define (manuf-days id) (let ((d (manuf-def id))) (if d (nth d 2) 1)))
(define (manuf-space id) (let ((d (manuf-def id))) (if d (nth d 3) 0)))
(define (manuf-req id) (let ((d (manuf-def id))) (if d (nth d 4) '())))
(define (manuf-items id) (let ((d (manuf-def id))) (if d (nth d 5) '())))

(define (manuf-init!)
  (set! *mtab* (make-table))
  (set! *mids* '())
  (set! *m-queue* '())
  (set! *m-sel* 0)
  (set! *stores* (make-table))
  (for-each (lambda (m)
              (table-set! *mtab* (nth m 0) m)
              (set! *mids* (cons (nth m 0) *mids*)))
            *ox-manufacture*)
  (set! *mids* (reverse *mids*))
  (table-count *mtab*))

(define (manuf-unlocked? id)
  ;; все темы-требования должны быть открыты (в OpenXcom то же условие)
  (let ((ok #t))
    (for-each (lambda (r) (if (not (research-done? r)) (set! ok #f))) (manuf-req id))
    ok))

(define (stores-of id) (table-get *stores* id 0))

(define (manuf-start! id qty)
  (cond
   ((not (manuf-def id)) "НЕТ ТАКОГО ИЗДЕЛИЯ")
   ((not (manuf-unlocked? id)) "НУЖНЫ ИССЛЕДОВАНИЯ")
   ((< (table-get *xcom* "treasury" 0.0) (/ (* (manuf-cost id) qty) 1000.0)) "НЕТ СРЕДСТВ")
   (else
    (table-set! *xcom* "treasury"
                (- (table-get *xcom* "treasury" 0.0) (/ (* (manuf-cost id) qty) 1000.0)))
    (set! *m-queue* (cons (list id (max 1 (manuf-days id)) qty) *m-queue*))
    (log! (string-append "производство: " id " x" (number->string qty)))
    "ОК")))

(define (w-manuf-step!)
  ;; один день: первый в очереди продвигается; завершённый уходит на склад
  (if (null? *m-queue*) #f
      (let* ((job (car *m-queue*))
             (id (nth job 0)) (days (nth job 1)) (qty (nth job 2)))
        (if (<= days 1)
            (begin
              (table-set! *stores* id (+ (stores-of id) qty))
              (stat-add! "manufactured" qty)
              (log! (string-append "готово: " id " x" (number->string qty)))
              (set! *m-queue* (cdr *m-queue*)))
            (set! *m-queue* (cons (list id (- days 1) qty) (cdr *m-queue*))))
        #t)))

;; ——— UFOpaedia: статьи к открытым темам ———
(define (upedia-for id)
  (let ((found #f))
    (for-each (lambda (e) (if (string=? (nth e 0) id) (set! found e))) *ox-upedia*)
    found))

(define (upedia-known)
  ;; список открытых тем, по которым есть статья
  (let ((out '()))
    (for-each (lambda (e)
                (if (research-done? (nth e 0)) (set! out (cons e out))))
              *ox-upedia*)
    (reverse out)))

;; ——— ЗАКАЗ (трансфер): покупка изделия с доставкой через N дней ———
(define *orders* '())
(define (order-item! id qty)
  (let ((cost (* qty (manuf-cost id))))
    (if (< (table-get *xcom* "treasury" 0.0) (/ cost 1000.0)) "НЕТ СРЕДСТВ"
        (begin
          (table-set! *xcom* "treasury"
                      (- (table-get *xcom* "treasury" 0.0) (/ cost 1000.0)))
          (set! *orders* (append *orders* (list (list id 3 qty))))
          (log! (string-append "ЗАКАЗ: " id " x" (number->string qty) " — доставка 3 дня"))
          "ОК"))))

(define (orders-step!)
  ;; доставка: через 3 дня изделия падают на склад
  (let ((out '()))
    (for-each (lambda (o)
                (let ((d (- (nth o 1) 1)))
                  (if (<= d 0)
                      (begin
                        (table-set! *stores* (nth o 0)
                                    (+ (table-get *stores* (nth o 0) 0) (nth o 2)))
                        (log! (string-append "ДОСТАВЛЕНО: " (nth o 0))))
                      (set! out (cons (list (nth o 0) d (nth o 2)) out)))))
              *orders*)
    (set! *orders* (reverse out))
    (length *orders*)))
