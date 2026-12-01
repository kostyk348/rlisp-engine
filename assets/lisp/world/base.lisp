;; base.lisp — БАЗА X-COM на данных OpenXcom (facilities.rul)
;;
;; Из оригинала: 17 построек с buildCost / buildTime / monthlyCost и эффектами
;; (labs, workshops, personnel, radarRange, defense, storage).
;; Своё: сетка 6×6, очередь строительства по дням, влияние на науку и содержание.
;;
;; Клетка базы: (id дней anchor) — anchor=1 только у левой-верхней клетки объекта,
;; поэтому одинаковые постройки считаются раздельно, а снос убирает только свою группу.
;;
;; Стоимость в данных — доллары, казна X-COM — в тысячах (k$), отсюда /1000.

(define *base-w* 6)
(define *base-h* 6)
(define *base* (make-table))
(define *fac-tab* (make-table))
(define *fac-ids* '())
(define *base-cursor* 14)
(define *base-build-i* 0)

(define (fac-def id) (table-get *fac-tab* id #f))
(define (fac-cost id) (let ((d (fac-def id))) (if d (nth d 1) 0)))
(define (fac-days id) (let ((d (fac-def id))) (if d (nth d 2) 0)))
(define (fac-monthly id) (let ((d (fac-def id))) (if d (nth d 3) 0)))
(define (fac-size id) (let ((d (fac-def id))) (if d (nth d 4) 1)))
(define (fac-labs id) (let ((d (fac-def id))) (if d (nth d 5) 0)))
(define (fac-shops id) (let ((d (fac-def id))) (if d (nth d 6) 0)))
(define (fac-staff id) (let ((d (fac-def id))) (if d (nth d 7) 0)))
(define (fac-radar id) (let ((d (fac-def id))) (if d (nth d 8) 0)))
(define (fac-defense id) (let ((d (fac-def id))) (if d (nth d 9) 0)))
(define (fac-storage id) (let ((d (fac-def id))) (if d (nth d 10) 0)))

;; ——— сетка ———

(define (base-cell idx) (table-get *base* idx #f))

(define (base-group-cells idx id)
  (if (= (fac-size id) 2)
      (list idx (+ idx 1) (+ idx *base-w*) (+ idx *base-w* 1))
      (list idx)))

(define (base-set! idx id days)
  (let ((cells (base-group-cells idx id)) (first #t))
    (for-each (lambda (c)
                (table-set! *base* c (list id days (if first 1 0)))
                (set! first #f))
              cells)
    #t))

(define (base-place! idx id) (base-set! idx id 0))

(define (base-free? idx id)
  (let ((x (mod idx *base-w*)) (y (floor (/ idx *base-w*))) (ok #t))
    (if (table-has? *base* idx) (set! ok #f))
    (if (= (fac-size id) 2)
        (begin
          (if (or (>= x (- *base-w* 1)) (>= y (- *base-h* 1))) (set! ok #f))
          (if (or (table-has? *base* (+ idx 1))
                  (table-has? *base* (+ idx *base-w*))
                  (table-has? *base* (+ idx *base-w* 1)))
              (set! ok #f))))
    ok))

;; ——— стартовая база: лифт 2×2 в центре, казармы и лаборатория рядом ———

(define (base-init!)
  (set! *base* (make-table))
  (set! *fac-tab* (make-table))
  (set! *fac-ids* '())
  (for-each (lambda (f)
              (table-set! *fac-tab* (nth f 0) f)
              (set! *fac-ids* (cons (nth f 0) *fac-ids*)))
            *ox-facilities*)
  (set! *fac-ids* (reverse *fac-ids*))
  (base-place! 14 "ACCESS_LIFT")
  (base-place! 8 "LIVING_QUARTERS")
  (base-place! 26 "LABORATORY")
  (set! *base-cursor* 14)
  (set! *base-build-i* 0)
  (base-stats!))

;; ——— строительство и снос ———

(define (base-build! idx id)
  (let ((cost (/ (+ 0.0 (fac-cost id)) 1000.0)))
    (cond
     ((not (base-free? idx id)) "МЕСТО ЗАНЯТО")
     ((< (table-get *xcom* "treasury" 0.0) cost) "НЕТ СРЕДСТВ")
     (else
      (table-set! *xcom* "treasury" (- (table-get *xcom* "treasury" 0.0) cost))
      (base-set! idx id (max 1 (fac-days id)))
      (log! (string-append "база: строится " id))
      (base-stats!)
      "ОК"))))

(define (base-anchor-of idx)
  ;; для 2×2 ищем левую-верхнюю клетку группы; для 1×1 — сама клетка
  (let ((cell (base-cell idx)))
    (if (not cell) #f
        (let ((id (nth cell 0)))
          (cond
           ((= (nth cell 2) 1) idx)
           ((and (>= (mod idx *base-w*) 1)
                 (let ((left (base-cell (- idx 1))))
                   (and left (string=? (nth left 0) id))))
            (- idx 1))
           ((and (>= idx *base-w*)
                 (let ((up (base-cell (- idx *base-w*))))
                   (and up (string=? (nth up 0) id))))
            (- idx *base-w*))
           (else idx))))))

(define (base-demolish! idx)
  (let ((cell (base-cell idx)))
    (if (not cell) "ПУСТО"
        (let* ((id (nth cell 0))
               (anchor (base-anchor-of idx)))
          (for-each (lambda (c) (table-remove! *base* c))
                    (base-group-cells anchor id))
          (log! (string-append "база: снесено " id))
          (base-stats!)
          "ОК"))))

;; ——— день: достройка, пересчёт эффектов ———

(define (w-base-step!)
  (let ((i 0) (changed #f))
    (while (< i (* *base-w* *base-h*))
      (let ((cell (base-cell i)))
        (if cell
            (let ((id (nth cell 0)) (days (nth cell 1)) (anchor (nth cell 2)))
              (if (> days 0)
                  (begin
                    (if (and (= days 1) (= anchor 1))
                        (log! (string-append "база: достроено " id)))
                    (table-set! *base* i (list id (- days 1) anchor))
                    (set! changed #t))))))
      (set! i (+ i 1)))
    (if changed (base-stats!))
    #t))

(define (base-stats!)
  (let ((labs 0) (shops 0) (staff 0) (radar 0) (defense 0) (storage 0) (monthly 0.0)
        (i 0))
    (while (< i (* *base-w* *base-h*))
      (let ((cell (base-cell i)))
        (if (and cell (= (nth cell 2) 1) (= (nth cell 1) 0))
            (let ((id (nth cell 0)))
              (set! labs (+ labs (fac-labs id)))
              (set! shops (+ shops (fac-shops id)))
              (set! staff (+ staff (fac-staff id)))
              (set! radar (+ radar (fac-radar id)))
              (set! defense (+ defense (fac-defense id)))
              (set! storage (+ storage (fac-storage id)))
              (set! monthly (+ monthly (/ (+ 0.0 (fac-monthly id)) 1000.0))))))
      (set! i (+ i 1)))
    (table-set! *xcom* "labpts" labs)
    (table-set! *xcom* "shoppts" shops)
    (table-set! *xcom* "staff" staff)
    (table-set! *xcom* "radar" radar)
    (table-set! *xcom* "defense" defense)
    (table-set! *xcom* "storage" storage)
    (table-set! *xcom* "base-upkeep" monthly)
    monthly))

(define (base-upkeep-k) (table-get *xcom* "base-upkeep" 0.0))

(define (base-cells-built)
  (let ((n 0) (i 0))
    (while (< i (* *base-w* *base-h*))
      (let ((cell (base-cell i)))
        (if (and cell (= (nth cell 2) 1) (= (nth cell 1) 0)) (set! n (+ n 1))))
      (set! i (+ i 1)))
    n))

(define (base-building-count)
  (let ((n 0) (i 0))
    (while (< i (* *base-w* *base-h*))
      (let ((cell (base-cell i)))
        (if (and cell (= (nth cell 2) 1) (> (nth cell 1) 0)) (set! n (+ n 1))))
      (set! i (+ i 1)))
    n))
