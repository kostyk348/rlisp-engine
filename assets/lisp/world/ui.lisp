;; ui.lisp — интерфейс в стиле оригинального X-COM
;;
;; Оригинал: тёмно-синие панели с двойной рамкой, объёмные кнопки-бевелы,
;; янтарный текст заголовков, циановые подписи, красные предупреждения.
;; Здесь это набор примитивов поверх gpu-fill-rect / draw-text:
;;   (ui-panel x y w h)        — панель с рамкой и «заклёпками» по углам
;;   (ui-title x y txt)        — заголовок с подчёркиванием
;;   (ui-button x y w h txt on) — кнопка: светлая грань сверху-слева, тёмная снизу-справа
;;   (ui-row ...)              — строка списка с подсветкой выбора
;;   (ui-sep x y w)            — разделитель
;;   (ui-bar x y w frac col)   — полоска прогресса
;;   (ui-scroll ...)           — вертикальный ползунок
;;
;; Палитра — константами, чтобы все экраны выглядели одинаково.

;; ——— палитра ———
(define *ui-bg*      (list 0.043 0.059 0.102))   ;; фон окна
(define *ui-panel*   (list 0.106 0.137 0.200))   ;; тело панели
(define *ui-panel2*  (list 0.078 0.102 0.157))   ;; чередование строк
(define *ui-light*   (list 0.431 0.549 0.659))   ;; светлая грань
(define *ui-dark*    (list 0.020 0.027 0.039))   ;; тёмная грань
(define *ui-amber*   (list 1.000 0.776 0.302))   ;; заголовки
(define *ui-cyan*    (list 0.435 0.827 0.910))   ;; подписи
(define *ui-text*    (list 0.851 0.878 0.902))   ;; обычный текст
(define *ui-dim*     (list 0.502 0.541 0.588))   ;; приглушённый
(define *ui-red*     (list 0.886 0.337 0.294))
(define *ui-green*   (list 0.498 0.827 0.498))

(define (ui-fill x y w h col) (gpu-fill-rect x y w h (nth col 0) (nth col 1) (nth col 2)))
(define (ui-fill-a x y w h col a)
  (gpu-fill-rect-a x y w h (nth col 0) (nth col 1) (nth col 2) a))

;; ——— панель с двойной рамкой ———
(define (ui-panel x y w h)
  (ui-fill x y w h *ui-panel*)
  ;; внешняя тёмная рамка
  (ui-fill x y w 1 *ui-dark*)
  (ui-fill x (+ y h -1) w 1 *ui-dark*)
  (ui-fill x y 1 h *ui-dark*)
  (ui-fill (+ x w -1) y 1 h *ui-dark*)
  ;; внутренняя светлая
  (ui-fill (+ x 1) (+ y 1) (- w 2) 1 *ui-light*)
  (ui-fill (+ x 1) (+ y h -2) (- w 2) 1 *ui-light*)
  (ui-fill (+ x 1) (+ y 1) 1 (- h 2) *ui-light*)
  (ui-fill (+ x w -2) (+ y 1) 1 (- h 2) *ui-light*)
  ;; «заклёпки» в углах
  (ui-fill (+ x 2) (+ y 2) 1 1 *ui-amber*)
  (ui-fill (+ x w -3) (+ y 2) 1 1 *ui-amber*)
  (ui-fill (+ x 2) (+ y h -3) 1 1 *ui-amber*)
  (ui-fill (+ x w -3) (+ y h -3) 1 1 *ui-amber*))

;; ——— заголовок панели ———
(define (ui-title x y txt)
  (draw-text txt x y 1 *ui-amber*)
  (ui-fill x (+ y 7) (- (* 5 (string-length txt)) 2) 1 *ui-dark*))

;; ——— кнопка ———
(define (ui-button x y w h txt on)
  (let ((base (if on (list 0.196 0.259 0.353) (list 0.157 0.200 0.271))))
    (ui-fill x y w h base)
    (if on
        (begin ;; «вдавленная»
          (ui-fill x y w 1 *ui-dark*)
          (ui-fill x y 1 h *ui-dark*)
          (ui-fill x (+ y h -1) w 1 *ui-light*)
          (ui-fill (+ x w -1) y 1 h *ui-light*))
        (begin ;; «выпуклая»
          (ui-fill x y w 1 *ui-light*)
          (ui-fill x y 1 h *ui-light*)
          (ui-fill x (+ y h -1) w 1 *ui-dark*)
          (ui-fill (+ x w -1) y 1 h *ui-dark*)))
    (draw-text txt (+ x 4) (+ y (floor (/ (- h 5) 2))) 1
               (if on *ui-amber* *ui-text*))))

;; ——— строка списка ———
(define (ui-row x y w h selected alt)
  (cond (selected (ui-fill x y w h (list 0.180 0.286 0.376)))
        (alt (ui-fill x y w h *ui-panel2*))
        (else #f))
  (if selected (ui-fill x y 2 h *ui-amber*) #f))

;; ——— разделитель ———
(define (ui-sep x y w)
  (ui-fill x y w 1 *ui-dark*)
  (ui-fill x (+ y 1) w 1 *ui-light*))

;; ——— полоса прогресса ———
(define (ui-bar x y w frac col)
  (ui-fill x y w 6 *ui-dark*)
  (let ((fillw (max 1 (floor (* (- w 2) (if (> frac 1.0) 1.0 (if (< frac 0.0) 0.0 frac)))))))
    (ui-fill (+ x 1) (+ y 1) fillw 4 col)
    (ui-fill (+ x 1) (+ y 1) fillw 1 (list (min 1.0 (+ (nth col 0) 0.2))
                                           (min 1.0 (+ (nth col 1) 0.2))
                                           (min 1.0 (+ (nth col 2) 0.2))))))

;; ——— ползунок прокрутки ———
(define (ui-scroll x y h pos total)
  (ui-fill x y 3 h *ui-dark*)
  (if (> total 0)
      (let* ((kh (max 6 (floor (/ (* h (min total 12)) total))))
             (ky (+ y (floor (/ (* (- h kh) (min pos (- total 1))) (max 1 (- total 1)))))))
        (ui-fill x ky 3 kh *ui-light*))
      #f))

;; ——— табло статуса (строка «ключ: значение») ———
(define (ui-kv x y k v col)
  (draw-text k x y 1 *ui-dim*)
  (draw-text v (+ x (* 5 (+ (string-length k) 1))) y 1 col))

;; ——— шапка экрана: заголовок + подсказка справа ———
(define (ui-header title right)
  (ui-fill 0 0 320 15 *ui-dark*)
  (ui-fill 0 15 320 1 *ui-light*)
  (draw-text title 5 5 1 *ui-amber*)
  (draw-text right (- 315 (* 5 (string-length right))) 5 1 *ui-dim*)
  (ui-fill 3 3 1 9 *ui-amber*))

;; ——— обрезка строки (свой, чтобы ui.lisp не зависел от geoscape) ———
(define (ui-cut s n)
  (let ((len (string-length s)))
    (if (<= len n) s
        (let ((out "") (i 0))
          (while (< i n)
            (set! out (string-append out (string-at s i)))
            (set! i (+ i 1)))
          out))))

;; ——— нижняя строка подсказок ———
(define (ui-footer txt)
  (ui-fill 0 226 320 14 *ui-dark*)
  (ui-fill 0 226 320 1 *ui-light*)
  (draw-text (ui-cut txt 62) 5 230 1 *ui-dim*))
