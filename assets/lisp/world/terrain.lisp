;; terrain.lisp — БИОМЫ И ГЕНЕРАТОР КАРТ БОЯ
;;
;; Биомы взяты из mapScripts.rul OpenXcom:
;;   DEFAULT (лес/горы), FARM, DESERT, JUNGLE, POLAR, URBAN,
;;   MARS, ALIENBASE, XBASE.
;; Карта генерируется детерминированно от seed боя: у каждого биома своя
;; плотность укрытий, вода/дороги/пропсы. Никаких «шумов на глаз»: сетка
;; заполняется по правилам, а генератор возвращает статистику (стены/укрытия/
;; вода), чтобы это можно было проверить числом.

;; ——— описание биомов ———
;; (id имя r g b  плотность_укрытий  вода%  дорога%  пропс_шанс)
(define *biomes*
  (list
   (list "FOREST" "ЛЕС"        0.16 0.30 0.16  0.16  0.03  0.02  0.30)
   (list "FARM"   "ФЕРМА"      0.30 0.32 0.16  0.10  0.02  0.10  0.24)
   (list "DESERT" "ПУСТЫНЯ"    0.62 0.52 0.28  0.07  0.00  0.03  0.12)
   (list "JUNGLE" "ДЖУНГЛИ"    0.10 0.26 0.12  0.24  0.06  0.01  0.36)
   (list "POLAR"  "ПОЛЯРНЫЙ"   0.72 0.78 0.84  0.12  0.04  0.00  0.10)
   (list "URBAN"  "ГОРОД"      0.28 0.28 0.30  0.26  0.00  0.22  0.34)
   (list "MARS"   "МАРС"       0.55 0.24 0.16  0.18  0.00  0.00  0.08)
   (list "ALIENBASE" "БАЗА ПРИШЕЛЬЦЕВ" 0.22 0.20 0.32 0.30 0.00 0.00 0.20)
   (list "XBASE"  "БАЗА X-COM" 0.24 0.26 0.32  0.22  0.00  0.08  0.18)))

(define (biome-def id)
  (let ((out #f))
    (for-each (lambda (b) (if (and (not out) (string=? (nth b 0) id)) (set! out b))) *biomes*)
    (if out out (car *biomes*))))

(define (biome-name id) (nth (biome-def id) 1))
(define (biome-name->id b) (nth b 0))

;; ——— выбор биома по месту ———
(define (biome-for-site site)
  ;; site: (kind ufo mission lon lat ttl points region)
  (let* ((kind (nth site 0))
         (lat (nth site 4))
         (lon (nth site 3))
         (alat (abs lat)))
    (cond ((string=? kind "alien_base") "ALIENBASE")
          ((string=? kind "base_defense") "XBASE")
          ((>= alat 60) "POLAR")
          ((and (>= alat 15) (<= alat 35)
                (or (and (>= lon -20) (<= lon 60))
                    (and (>= lon -120) (<= lon -70)))) "DESERT")
          ((< alat 15) "JUNGLE")
          ;; в умеренных широтах — город, ферма или лес по детерминированному признаку
          ((= (mod (floor (+ (* lon 3) (* lat 5))) 7) 0) "URBAN")
          ((= (mod (floor (+ (* lon 5) (* lat 3))) 5) 0) "FARM")
          (else "FOREST"))))

;; ——— генерация карты ———
(define *b-props* '())     ;; (x y тип) — деревья/камни/машины
(define *b-biome* "FOREST")

;; детерминированное «случайное» число 0..n-1 от координат и seed
(define (rnd x y seed n)
  (mod (+ (* x 73) (* y 179) (* seed 31) (* x y 7)) n))

(define (fill-rect! x y w h code)
  (let ((yy y))
    (while (< yy (+ y h))
      (let ((xx x))
        (while (< xx (+ x w))
          (if (and (>= xx 1) (< xx (- *b-w* 1)) (>= yy 1) (< yy (- *b-h* 1)))
              (table-set! *b-tiles* (b-idx xx yy) code))
          (set! xx (+ xx 1))))
      (set! yy (+ yy 1)))))

(define (rect-outline! x y w h code)
  (fill-rect! x y w 1 code)
  (fill-rect! x (+ y h -1) w 1 code)
  (fill-rect! x y 1 h code)
  (fill-rect! (+ x w -1) y 1 h code))

(define (door! x y w h side)
  ;; проём в стене здания: side 0 верх, 1 низ, 2 лево, 3 право
  (cond ((= side 0) (fill-rect! (+ x (floor (/ w 2)) -1) y 2 1 0))
        ((= side 1) (fill-rect! (+ x (floor (/ w 2)) -1) (+ y h -1) 2 1 0))
        ((= side 2) (fill-rect! x (+ y (floor (/ h 2)) -1) 1 2 0))
        (else (fill-rect! (+ x w -1) (+ y (floor (/ h 2)) -1) 1 2 0))))

(define (building! x y w h code side)
  (rect-outline! x y w h code)
  (door! x y w h side))

(define (cluster! cx cy r code seed)
  ;; куча укрытий (деревья/камни) пятном
  (let ((dx (- r)) (dy (- r)))
    (while (<= dx r)
      (set! dy (- r))
      (while (<= dy r)
        (if (and (<= (+ (* dx dx) (* dy dy)) (* r r))
                 (= (mod (rnd (+ cx dx) (+ cy dy) seed 10) 10) 0))
            (fill-rect! (+ cx dx) (+ cy dy) 1 1 code))
        (set! dy (+ dy 1)))
      (set! dx (+ dx 1)))))

;; ——— биомные застройщики ———
(define (gen-urban! seed)
  ;; 6 зданий по сетке с улицами шириной 2
  (let ((gs (list (list 6 6 9 7) (list 20 5 8 6) (list 33 7 10 8)
                  (list 7 22 7 9) (list 20 20 11 7) (list 35 24 9 9)))
        (i 0))
    (for-each (lambda (b)
                (building! (nth b 0) (nth b 1) (nth b 2) (nth b 3) 1
                           (mod (+ i seed) 4))
                ;; машины/ящики у стен
                (fill-rect! (+ (nth b 0) 1) (+ (nth b 1) (nth b 3) 1) 2 1 2)
                (set! i (+ i 1)))
              gs))
  (cluster! 15 35 4 2 seed)
  (cluster! 42 18 3 2 (+ seed 5)))

(define (gen-farm! seed)
  ;; поля: полосы укрытий (посевы), заборы с проёмами, фермерский дом
  (building! 32 8 8 7 1 2)
  (fill-rect! 4 20 16 10 2)
  (fill-rect! 22 22 10 12 2)
  (let ((x 4))
    (while (< x 46)
      (if (> (mod (+ x seed) 9) 2) (fill-rect! x 34 1 10 1))
      (set! x (+ x 2))))
  (cluster! 12 10 4 2 seed))

(define (gen-forest! seed)
  (let ((i 0))
    (while (< i 14)
      (cluster! (+ 4 (rnd i 1 seed 42)) (+ 4 (rnd i 2 seed 42)) (+ 2 (rnd i 3 seed 2)) 2 seed)
      (set! i (+ i 1))))
  (cluster! 25 25 3 2 (+ seed 9)))

(define (gen-jungle! seed)
  (gen-forest! seed)
  ;; болота/ручьи
  (let ((i 0))
    (while (< i 5)
      (let ((x (+ 6 (rnd i 7 seed 36))) (y (+ 6 (rnd i 11 seed 36))))
        (fill-rect! x y (+ 2 (rnd i 13 seed 3)) (+ 2 (rnd i 17 seed 3)) 3))
      (set! i (+ i 1)))))

(define (gen-desert! seed)
  ;; редкие камни, две воронки, обломки
  (cluster! 14 14 3 2 seed)
  (cluster! 34 30 4 2 (+ seed 3))
  (fill-rect! 20 20 5 4 2)
  (fill-rect! 21 21 3 2 0)
  (let ((i 0))
    (while (< i 18)
      (fill-rect! (+ 2 (rnd i 5 seed 44)) (+ 2 (rnd i 9 seed 44)) 1 1 1)
      (set! i (+ i 1)))))

(define (gen-polar! seed)
  ;; ледяные гряды: линии стен с проёмами + полыньи
  (let ((y 8))
    (while (< y 44)
      (let ((x 2))
        (while (< x 48)
          (if (> (mod (+ x y seed) 7) 1) (fill-rect! x y 1 1 1))
          (set! x (+ x 1))))
      (set! y (+ y 7))))
  (fill-rect! 30 20 6 5 3)
  (cluster! 10 35 3 2 seed))

(define (gen-alienbase! seed)
  ;; сетка комнат: стены через каждые 10 клеток, двери в каждой стене
  (let ((y 6))
    (while (< y 45)
      (fill-rect! 6 y 38 1 1)
      (fill-rect! (+ 6 (rnd y 1 seed 34)) y 3 1 0)
      (set! y (+ y 10))))
  (let ((x 12))
    (while (< x 46)
      (fill-rect! x 6 1 38 1)
      (fill-rect! x (+ 6 (rnd 1 x seed 30)) 1 3 0)
      (set! x (+ x 10))))
  (cluster! 24 24 3 2 seed))

(define (gen-xbase! seed)
  ;; ангары и коридоры базы X-COM
  (building! 6 6 10 8 1 3)
  (building! 24 6 12 8 1 2)
  (building! 10 24 10 10 1 1)
  (building! 30 26 9 9 1 0)
  (fill-rect! 16 10 8 1 0)
  (fill-rect! 20 14 1 10 0)
  (cluster! 40 8 2 2 seed))


;; ——— КОРАБЛИ ПРИШЕЛЬЦЕВ: интерьеры по типу НЛО ———
;; Размеры корпуса в клетках (ширина высота) — от разведчика к линкору.
(define *ufo-hulls*
  (list (list "small_scout" 9 9) (list "medium_scout" 13 11)
        (list "large_scout" 17 13) (list "abductor" 19 15)
        (list "harvester" 21 15) (list "supply_ship" 21 21)
        (list "terror_ship" 21 21) (list "battleship" 25 25)))

(define (ufo-hull id)
  (let ((out #f))
    (for-each (lambda (u) (if (and (not out) (string=? (nth u 0) id)) (set! out u))) *ufo-hulls*)
    (if out out (list id 13 11))))

(define (gen-ufo! ufo-id cx cy seed)
  ;; корпус: овальный контур стен + внутренние переборки с дверями
  (let* ((hull (ufo-hull ufo-id))
         (w (nth hull 1))
         (h (nth hull 2))
         (x0 (- cx (floor (/ w 2))))
         (y0 (- cy (floor (/ h 2))))
         (rx (/ w 2.0))
         (ry (/ h 2.0))
         (x x0))
    ;; контур: эллипс
    (while (< x (+ x0 w))
      (let ((y y0))
        (while (< y (+ y0 h))
          (let* ((dx (/ (- (+ x 0.5) cx) rx))
                 (dy (/ (- (+ y 0.5) cy) ry))
                 (d (+ (* dx dx) (* dy dy))))
            (if (and (<= d 1.0) (> d 0.72))
                (fill-rect! x y 1 1 4))        ;; обшивка (металл)
            (if (<= d 0.72)
                (fill-rect! x y 1 1 5)))       ;; пол корабля
          (set! y (+ y 1))))
      (set! x (+ x 1)))
    ;; нос и корма: утолщение
    (fill-rect! (- cx 3) (- y0 1) 7 2 4)
    (fill-rect! (- cx 3) (+ y0 h -1) 7 2 4)
    ;; переборки: две поперечные стены с дверями
    (fill-rect! (+ x0 3) (+ y0 3) 1 (- h 6) 4)
    (fill-rect! (- (+ x0 w) 4) (+ y0 3) 1 (- h 6) 4)
    (fill-rect! (+ x0 3) (+ cy -1) 1 3 5)
    (fill-rect! (- (+ x0 w) 4) (+ cy -1) 1 3 5)
    ;; мостик (верх) и двигатели (низ) — укрытия
    (fill-rect! (- cx 3) (+ y0 3) 6 3 2)
    (fill-rect! (- cx 4) (+ y0 h -6) 8 3 2)
    (list w h x0 y0)))

(define (gen-xbase-rooms! seed)
  ;; база X-COM: комнаты по сетке, соединённые коридорами шириной 2
  ;; (ангар, жилой блок, лаборатория, мастерская, склад, подъёмник)
  (let ((rooms (list (list 4 4 10 8 "Ангар") (list 22 4 8 7 "Лаборатория")
                     (list 36 4 9 7 "Мастерская") (list 4 22 8 7 "Жилой блок")
                     (list 18 22 8 7 "Столовая") (list 32 22 10 8 "Склад"))))
    (for-each (lambda (r)
                (let ((x (nth r 0)) (y (nth r 1)) (w (nth r 2)) (h (nth r 3)))
                  (rect-outline! x y w h 4)
                  (fill-rect! (+ x 1) (+ y 1) (- w 2) (- h 2) 5)
                  (door! x y w h (if (< y 15) 1 0))
                  ;; внутреннее оборудование комнаты
                  (fill-rect! (+ x 2) (+ y 2) 2 2 2)
                  (fill-rect! (+ x w -4) (+ y h -4) 2 2 2)))
              rooms))
  ;; коридоры
  (fill-rect! 14 7 8 2 0)
  (fill-rect! 30 7 6 2 0)
  (fill-rect! 14 25 4 2 0)
  (fill-rect! 26 25 6 2 0)
  (fill-rect! 40 11 2 11 0)
  (fill-rect! 8 18 2 4 0))

(define (map-gen! biome-id seed ufo-id)
  (set! *b-biome* biome-id)
  (set! *b-props* '())
  (set! *b-tiles* (make-table))
  (fill-rect! 0 0 *b-w* *b-h* 0)
  ;; периметр
  (rect-outline! 0 0 *b-w* *b-h* 1)
  (cond ((string=? biome-id "URBAN") (gen-urban! seed))
        ((string=? biome-id "FARM") (gen-farm! seed))
        ((string=? biome-id "JUNGLE") (gen-jungle! seed))
        ((string=? biome-id "POLAR") (gen-polar! seed))
        ((string=? biome-id "DESERT") (gen-desert! seed))
        ((string=? biome-id "ALIENBASE") (gen-alienbase! seed))
        ((string=? biome-id "XBASE") (gen-xbase-rooms! seed))
        ((string=? biome-id "MARS") (gen-desert! seed))
        (else (gen-forest! seed)))
  ;; корабль пришельцев поверх ландшафта (крушение/посадка)
  (if (and ufo-id (not (string=? ufo-id ""))
           (not (string=? biome-id "XBASE"))
           (not (string=? biome-id "ALIENBASE")))
      (gen-ufo! ufo-id (floor (/ *b-w* 2)) (floor (/ *b-h* 2)) seed))
  ;; зоны высадки: левая и правая колонки чисты
  (let ((y 1))
    (while (< y (- *b-h* 1))
      (fill-rect! 1 y 3 1 0)
      (fill-rect! (- *b-w* 4) y 3 1 0)
      (set! y (+ y 1))))
  ;; пропсы-декор
  (let ((i 0))
    (while (< i 24)
      (let ((x (+ 3 (rnd i 3 seed 44))) (y (+ 3 (rnd i 5 seed 44))))
        (if (= (table-get *b-tiles* (b-idx x y) 0) 0)
            (set! *b-props* (cons (list x y (mod i 4)) *b-props*))))
      (set! i (+ i 1))))
  (if (defined? 'b-map->buf!) (b-map->buf!) #f)
  (if (defined? 'b-palette) (set! *b-pal* (b-palette)) #f)
  (map-stats))

(define (map-stats)
  ;; статистика карты: стены, вода, пропсы — для проверки числом
  (let ((walls 0) (water 0) (floor 0) (x 0) (y 0))
    (while (< y *b-h*)
      (set! x 0)
      (while (< x *b-w*)
        (let ((t (table-get *b-tiles* (b-idx x y) 0)))
          (cond ((= t 1) (set! walls (+ walls 1)))
                ((= t 3) (set! water (+ water 1)))
                (else (set! floor (+ floor 1)))))
        (set! x (+ x 1)))
      (set! y (+ y 1)))
    (list walls water floor (length *b-props*))))

(define (biome-color kind idx)
  ;; цвет плитки по биому: 0 пол, 1 стена, 3 вода, 2 укрытие
  (let* ((b (biome-def *b-biome*))
         (r (nth b 2)) (g (nth b 3)) (bl (nth b 4)))
    (cond
     ;; стены: заметно светлее пола, с холодным оттенком
     ((= idx 1) (list (min 1.0 (+ r 0.34)) (min 1.0 (+ g 0.34)) (min 1.0 (+ bl 0.30))))
     ;; вода: тёмно-синяя
     ((= idx 3) (list 0.10 0.22 0.38))
     ;; укрытие: темнее пола (кусты/ящики читаются как тёмные пятна)
     ((= idx 2) (list (max 0.0 (- r 0.10)) (max 0.0 (- g 0.06)) (max 0.0 (- bl 0.08))))
     (else (list r g bl)))))
