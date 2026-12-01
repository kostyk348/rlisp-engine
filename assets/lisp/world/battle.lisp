;; battle.lisp — ТАКТИЧЕСКИЙ БОЙ (battlescape) X-COM на rlisp-engine
;;
;; Цифры — из данных OpenXcom:
;;   солдат: TU 60, HP 40 (soldiers.rul maxStats), пистолет: урон 26, точность 60, 18 TU (items.rul)
;;   сектоид: TU 54, HP 30 (units.rul), стреляет тем же пистолетом.
;; Графика — CC0 (Kenney/OpenGameArt), см. assets/battle/SOURCE-*.md.
;;
;; Что упрощено (честно): сетка 12×12 вместо 40×40 карт, один уровень, без брони и морали,
;; ход — шаг на клетку, нет свободного прицеливания (только «огонь по цели»).
;; Всё остальное — как в оригинале: TU тратятся, LOS проверяется, ход по очереди.

(define *b-w* 50)     ;; как в оригинале: карта боя 50×50
(define *b-h* 50)
(define *b-tiles* (make-table))
(define *b-units* '())
(define *b-sel* 0)
(define *b-turn* 'xcom)
(define *b-over* #f)
(define *b-log* "")
(define *b-tex* (make-table))       ;; frame -> texture id
(define *b-seed* 1)

(define (b-idx x y) (+ (* y *b-w*) x))
(define (b-tile x y) (table-get *b-tiles* (b-idx x y) 0))
(define *b-buf* #f)        ;; f32vec кодов тайлов для tilemap-draw
(define *b-cam-x* 0)
(define *b-pal* '())
(define *b-cam-y* 0)

(define (b-prop? x y)
  ;; пропс биома (дерево/камень/машина) — тоже укрытие
  (let ((found #f))
    (for-each (lambda (pr) (if (and (= (car pr) x) (= (cadr pr) y)) (set! found #t))) *b-props*)
    found))

(define (b-wall? x y)
  ;; стена, вода или пропс перекрывают движение и линию огня
  (or (>= (b-tile x y) 1) (b-prop? x y)))

(define (b-map->buf!)
  ;; f32-вектор кодов тайлов: нативный рендер читает его без конвертации
  (let ((n (* *b-w* *b-h*)))
    (if (or (not *b-buf*) (< (f32vec-length *b-buf*) n))
        (set! *b-buf* (make-f32vec n 0.0)))
    (let ((i 0))
      (while (< i n)
        (f32vec-set! *b-buf* i (+ 0.0 (table-get *b-tiles* i 0)))
        (set! i (+ i 1)))))
  *b-buf*)

(define (b-unit-new side x y frame hp tu name)
  (let ((u (make-table)))
    (table-set! u "side" side)
    (table-set! u "x" x)
    (table-set! u "y" y)
    (table-set! u "hp" hp)
    (table-set! u "maxhp" hp)
    (table-set! u "tu" tu)
    (table-set! u "maxtu" tu)
    (table-set! u "frame" frame)
    (table-set! u "name" name)
    (table-set! u "alive" #t)
    u))

;; ——— генерация карты (детерминированно от seed) ———
(define (battle-new seed)
  (random-seed seed)
  (set! *b-seed* seed)
  (set! *b-tiles* (make-table))
  (set! *b-units* '())
  (set! *b-sel* 0)
  (set! *b-turn* 'xcom)
  (set! *b-over* #f)
  (set! *b-log* "ОПЕРАЦИЯ НАЧАТА")
  (set! *b-smoke* '())
  ;; карта по биому: генератор terrain.lisp (стены, вода, дороги, пропсы)
  (map-gen! *b-biome-hint* seed *b-ufo-hint*)
  ;; отряд: бойцы из ростера (характеристики из soldiers.rul), пришельцы справа
  (let ((squad (roster-ready)) (i 0))
    (for-each
     (lambda (sol)
       (let ((u (b-unit-new 'xcom 4 (+ 18 (* i 3)) i
                            (table-get sol "health" 25)
                            (table-get sol "tu" 50)
                            (table-get sol "name" "БОЕЦ"))))
         (let* ((wid (table-get sol "weapon" "STR_RIFLE"))
                (w (weapon-def wid))
                (wacc (if w (nth w 1) 60))
                (wtu (if w (nth w 2) 25))
                (wpow (if w (nth w 4) 26))
                (wclip (if w (nth w 5) 20))
                ;; точность выстрела = оружие + половина поправки на навык стрельбы
                (firing (table-get sol "firing" 60)))
           (table-set! u "acc" (max 5 (min 95 (floor (+ wacc (/ (- firing 60) 2))))))
           (table-set! u "tu-cost" wtu)
           (table-set! u "dmg" wpow)
           (table-set! u "weapon" wid)
           (table-set! u "ammo" wclip)
           (table-set! u "grenades" 2)
           (table-set! u "armor" (armor-front (table-get sol "armor" "STR_NONE_UC")))
           (table-set! u "morale" 100)
           (table-set! u "soldier" sol)
           (table-set! u "reactions" (table-get sol "reactions" 35)))
         (table-set! u "soldier" sol)
         (set! *b-units* (cons u *b-units*)))
       (set! i (+ i 1)))
     squad))
  ;; пришельцы: тяжёлая плазма (items.rul) — урон 85, точность 65, 30 TU
  (let ((frames (if (string=? *art-source* "cc0") (list 5 6 7) (list 1 2 3))) (i 0))
    (for-each
     (lambda (f)
       (let* ((leader (and (= i 0) (> (length frames) 1)))
              (hp (if leader 45 30))
              (ax (if (string=? *b-ufo-hint* "")
                      (- *b-w* 6)
                      (+ (floor (/ *b-w* 2)) -3 (mod (* i 5) 7))))
              (ay (if (string=? *b-ufo-hint* "")
                      (+ 18 (* i 3))
                      (+ (floor (/ *b-h* 2)) -3 (mod (* i 4) 6))))
              (a (b-unit-new 'alien ax ay f hp 54
                             (if leader "КОМАНДИР"
                                 (string-append "СЕКТОИД-" (number->string (+ i 1)))))))
         (table-set! a "leader" leader)
         (table-set! a "acc" 65)
         (table-set! a "tu-cost" 30)
         (table-set! a "dmg" 85)
         (table-set! a "weapon" "ALIEN_HEAVY_PLASMA")
         (table-set! a "grenades" 1)
         (table-set! a "reactions" 40)
         (table-set! a "armor" (armor-front "SECTOID_ARMOR"))
         (table-set! a "morale" 100)
         (table-set! a "ammo" 99)
         (set! *b-units* (cons a *b-units*)))
       (set! i (+ i 1)))
     frames))
  (set! *b-units* (reverse *b-units*))
  *b-units*)

;; ——— юниты ———
(define (b-unit-at x y)
  (let ((found #f))
    (for-each (lambda (u)
                (if (and (table-get u "alive" #f)
                         (= (table-get u "x" 0) x)
                         (= (table-get u "y" 0) y))
                    (set! found u)))
              *b-units*)
    found))

(define (b-side-alive side)
  (let ((n 0))
    (for-each (lambda (u)
                (if (and (table-get u "alive" #f) (eq? (table-get u "side" 'x) side))
                    (set! n (+ n 1))))
              *b-units*)
    n))

(define (b-depth u) (+ (table-get u "x" 0) (table-get u "y" 0)))

(define (sort-by-depth units)
  ;; сортировка по глубине (x+y): дальние рисуются первыми
  (let ((out '()))
    (for-each (lambda (u)
                (let ((pos out) (placed #f))
                  ;; вставляем перед первым элементом с большей глубиной
                  (let ((acc '()))
                    (for-each (lambda (v)
                                (if (and (not placed) (> (b-depth v) (b-depth u)))
                                    (begin (set! acc (cons u acc)) (set! placed #t)))
                                (set! acc (cons v acc)))
                              out)
                    (set! out (reverse acc)))
                  (if (not placed) (set! out (append out (list u))) #f)))
              units)
    out))

(define (b-alive-units)
  (filter (lambda (u) (table-get u "alive" #f)) *b-units*))

(define (b-next-player-unit!)
  ;; выбрать живого бойца с TU (для удобства: ближайший к текущему индексу)
  (let ((n (length *b-units*)) (i 0) (found #f))
    (while (and (< i n) (not found))
      (let ((u (nth *b-units* i)))
        (if (and (table-get u "alive" #f)
                 (eq? (table-get u "side" 'x) 'xcom)
                 (>= (table-get u "tu" 0) 4))
            (begin (set! *b-sel* i) (set! found #t))))
      (set! i (+ i 1)))
    found))

;; ——— дым ———
(define *b-smoke* '())
(define *b-bg* 0)
(define *b-biome-hint* "FOREST")
(define *b-ufo-hint* "")
(define *art-source* "cc0")

(define (b-smoke? x y)
  (let ((found #f))
    (for-each (lambda (c)
                (if (and (= (car c) x) (= (cadr c) y) (nth c 2)) (set! found #t)))
              *b-smoke*)
    found))

(define (b-smoke-add! x y ttl)
  (let ((dx -1) (dy -1))
    (while (< dx 2)
      (while (< dy 2)
        (if (and (>= (+ x dx) 0) (< (+ x dx) *b-w*) (>= (+ y dy) 0) (< (+ y dy) *b-h*))
            (set! *b-smoke* (cons (list (+ x dx) (+ y dy) ttl) *b-smoke*)))
        (set! dy (+ dy 1)))
      (set! dy -1)
      (set! dx (+ dx 1))))
  (length *b-smoke*))

(define (b-smoke-step!)
  ;; срок жизни облака уменьшается каждый ход
  (let ((out '()))
    (for-each (lambda (c)
                (let ((t (- (nth c 2) 1)))
                  (if (> t 0) (set! out (cons (list (car c) (cadr c) t) out)))))
              *b-smoke*)
    (set! *b-smoke* out)
    (length *b-smoke*)))

;; ——— LOS (Брезенхэм по клеткам) ———
(define (b-los? x0 y0 x1 y1)
  (let* ((dx (abs (- x1 x0))) (dy (abs (- y1 y0)))
         (sx (if (< x0 x1) 1 -1)) (sy (if (< y0 y1) 1 -1))
         (err (- dx dy)) (x x0) (y y0) (blocked #f) (guard 0))
    (while (and (not blocked) (< guard 40) (or (not (= x x1)) (not (= y y1))))
      (let ((e2 (* 2 err)))
        (if (> e2 (- 0 dy)) (begin (set! err (- err dy)) (set! x (+ x sx))))
        (if (< e2 dx) (begin (set! err (+ err dx)) (set! y (+ y sy)))))
      (if (and (not (= x x1)) (not (= y y1))
               (or (b-wall? x y) (b-smoke? x y)))
          (set! blocked #t))
      (set! guard (+ guard 1)))
    (not blocked)))

;; ——— действия ———
;; ——— граната: радиус 2, урон падает с расстоянием, оставляет дым ———
(define (b-explode! tx ty power)
  ;; граната: радиус 2, урон падает с расстоянием; с шансом 30% пришелец
  ;; достаётся оглушённым (пленный), иначе погибает
  (for-each
   (lambda (u)
     (if (table-get u "alive" #f)
         (let ((d (max (abs (- (table-get u "x" 0) tx))
                       (abs (- (table-get u "y" 0) ty)))))
           (if (<= d 2)
               (let ((dmg (- power (* 9 d))))
                 (table-set! u "hp" (- (table-get u "hp" 0)
                                       (max 1 (- dmg (table-get u "armor" 0)))))
                 (if (<= (table-get u "hp" 0) 0)
                     (if (and (eq? (table-get u "side" 'x) 'alien)
                              (< (random-int 1 100) 30))
                         (begin
                           (table-set! u "stunned" #t)
                           (table-set! u "alive" #f)
                           (table-set! *xcom* "prisoners"
                                       (+ (table-get *xcom* "prisoners" 0) 1))
                           (set! *b-log* (string-append (table-get u "name" "")
                                                        ": ОГЛУШЁН — ПЛЕННЫЙ")))
                         (begin
                           (table-set! u "alive" #f)
                           (b-morale-loss! u)
                           (set! *b-log* (string-append (table-get u "name" "") " УБИТ"))))
                     #f))
               #f))
         #f))
   *b-units*)
  (b-smoke-add! tx ty 3)
  *b-log*)

(define (b-stun! thrower target)
  ;; стан-удар в упор: 15 TU, шанс 60% — пришелец уходит в пленные
  (if (< (table-get thrower "tu" 0) 15) "НЕТ TU"
      (let ((adj (and (<= (abs (- (table-get thrower "x" 0) (table-get target "x" 0))) 1)
                      (<= (abs (- (table-get thrower "y" 0) (table-get target "y" 0))) 1))))
        (if (not adj) "НЕ В УПОР"
            (begin
              (table-set! thrower "tu" (- (table-get thrower "tu" 0) 15))
              (if (< (random-int 1 100) 60)
                  (begin
                    (table-set! target "alive" #f)
                    (table-set! target "stunned" #t)
                    (table-set! *xcom* "prisoners"
                                (+ (table-get *xcom* "prisoners" 0) 1))
                    (set! *b-log* (string-append (table-get target "name" "")
                                                 ": ОГЛУШЁН — ПЛЕННЫЙ"))
                    "ПЛЕНЁН")
                  (begin (set! *b-log* "СТАН-УДАР ПРОМАХ") "МИМО")))))))

(define (b-grenade! thrower tx ty)
  (if (< (table-get thrower "tu" 0) 25) "НЕТ TU"
      (if (<= (table-get thrower "grenades" 0) 0) "НЕТ ГРАНАТ"
          (begin
            (table-set! thrower "tu" (- (table-get thrower "tu" 0) 25))
            (table-set! thrower "grenades" (- (table-get thrower "grenades" 0) 1))
            (b-explode! tx ty 45)
            "ГРАНАТА"))))

;; ——— реакции: движение под огнём вызывает ответный выстрел ———
(define (b-reactions! mover)
  (let ((shots 0))
    (for-each
     (lambda (e)
       (if (and (table-get e "alive" #f)
                (not (eq? (table-get e "side" 'x) (table-get mover "side" 'x)))
                (>= (table-get e "tu" 0) (table-get e "tu-cost" 25))
                (b-los? (table-get e "x" 0) (table-get e "y" 0)
                        (table-get mover "x" 0) (table-get mover "y" 0))
                (< (random-int 1 100) (table-get e "reactions" 35)))
           (begin
             (b-shoot! e mover)
             (set! shots (+ shots 1)))))
     *b-units*)
    shots))

(define (b-move! u dx dy)
  (if (or (not (eq? (table-get u "side" 'x) 'xcom))
          (< (table-get u "tu" 0) 4))
      "НЕТ TU"
      (let* ((nx (+ (table-get u "x" 0) dx))
             (ny (+ (table-get u "y" 0) dy)))
        (cond
         ((or (< nx 0) (>= nx *b-w*) (< ny 0) (>= ny *b-h*)) "ЗА КАРТОЙ")
         ((b-wall? nx ny) "СТЕНА")
         ((b-unit-at nx ny) "ЗАНЯТО")
         (else
          (table-set! u "x" nx)
          (table-set! u "y" ny)
          (table-set! u "tu" (- (table-get u "tu" 0) 4))
          (b-check-end!)
          (if (not *b-over*) (b-reactions! u))
          "ОК")))))

(define (b-shoot! shooter target)
  ;; урон/точность/цена выстрела — из оружия бойца (items.rul), патроны расходуются
  (let ((cost (table-get shooter "tu-cost" 25))
        (dmg (table-get shooter "dmg" 26))
        (acc (table-get shooter "acc" 55))
        (ammo (table-get shooter "ammo" 99)))

    (cond
     ((< (table-get shooter "tu" 0) cost) "НЕТ TU")
     ((<= ammo 0)
      (set! *b-log* (string-append (table-get shooter "name" "") ": ПАТРОНЫ"))
      "НЕТ ПАТРОНОВ")
     ((not (b-los? (table-get shooter "x" 0) (table-get shooter "y" 0)
                   (table-get target "x" 0) (table-get target "y" 0)))
      (set! *b-log* "НЕТ ЛИНИИ ОГНЯ")
      "МИМО")
     (else
      (table-set! shooter "tu" (- (table-get shooter "tu" 0) cost))
      (table-set! shooter "ammo" (- ammo 1))
      (if (< (random-int 1 100) (max 5 (floor (* acc (/ (table-get shooter "morale" 100) 100.0)))))
          (begin
            (let ((raw (+ dmg (- (random-int 0 7) 3)))
                  (arm (table-get target "armor" 0)))
              (table-set! target "hp" (- (table-get target "hp" 0) (max 1 (- raw arm))))
              (table-set! target "morale" (max 0 (- (table-get target "morale" 100) 10))))
            (if (<= (table-get target "hp" 0) 0)
                (begin
                  (table-set! target "alive" #f)
                  (set! *b-log* (string-append (table-get target "name" "") " УНИЧТОЖЕН")))
                (set! *b-log* (string-append (table-get target "name" "") " РАНЕН")))
            "ПОПАЛ")
          (begin (set! *b-log* "ПРОМАХ") "МИМО"))))))

;; ——— ИИ пришельцев ———
(define (b-ai-target a)
  ;; ближайший живой боец X-COM
  (let ((tgt #f) (best 999))
    (for-each (lambda (u)
                (if (eq? (table-get u "side" 'x) 'xcom)
                    (let ((d (+ (abs (- (table-get u "x" 0) (table-get a "x" 0)))
                                (abs (- (table-get u "y" 0) (table-get a "y" 0))))))
                      (if (< d best) (begin (set! best d) (set! tgt u))))))
              (b-alive-units))
    tgt))


(define (b-passable? x y)
  (and (>= x 1) (< x (- *b-w* 1)) (>= y 1) (< y (- *b-h* 1))
       (not (b-wall? x y))))

(define (b-step-toward ax ay tx ty)
  ;; жадный шаг к цели: сначала уменьшаем большее расстояние, если клетка
  ;; занята/стена — пробуем боковые варианты. Возвращает (x y) или #f.
  (let* ((dx (- tx ax))
         (dy (- ty ay))
         (sx (if (> dx 0) 1 (if (< dx 0) -1 0)))
         (sy (if (> dy 0) 1 (if (< dy 0) -1 0)))
         (cands (list (list (+ ax sx) (+ ay sy))
                      (list (+ ax sx) ay)
                      (list ax (+ ay sy))
                      (list (+ ax sx) (- ay sy))
                      (list (- ax sx) (+ ay sy))
                      (list (- ax sx) ay)
                      (list ax (- ay sy))
                      (list (- ax sx) (- ay sy))))
         (out #f))
    (for-each (lambda (c)
                (if (and (not out) (b-passable? (car c) (cadr c))
                         (not (b-unit-at (car c) (cadr c))))
                    (set! out c)))
              cands)
    out))

(define (b-ai-step-one a)
  ;; один расход TU: огонь при линии огня, иначе шаг по найденному пути
  (let ((tgt (b-ai-target a)))
    (if (not tgt) #f
        (if (and (b-los? (table-get a "x" 0) (table-get a "y" 0)
                         (table-get tgt "x" 0) (table-get tgt "y" 0))
                 (>= (table-get a "tu" 0) (table-get a "tu-cost" 25)))
            (begin (b-shoot! a tgt) #t)
            (let ((step (b-step-toward (table-get a "x" 0) (table-get a "y" 0)
                                    (table-get tgt "x" 0) (table-get tgt "y" 0))))
              (if (and step (not (b-unit-at (car step) (cadr step))))
                  (begin
                    (table-set! a "x" (car step))
                    (table-set! a "y" (cadr step))
                    (table-set! a "tu" (- (table-get a "tu" 0) 4))
                    #t)
                  #f))))))

(define (b-ai-step!)
  (let ((aliens (filter (lambda (u) (eq? (table-get u "side" 'x) 'alien)) (b-alive-units))))
    (for-each
     (lambda (a)
       (let ((steps 0) (acted #t))
         (while (and acted (< steps 10) (>= (table-get a "tu" 0) 4))
           (set! acted (b-ai-step-one a))
           (set! steps (+ steps 1)))))
     aliens)))

(define (b-finish-roster!)
  ;; зафиксировать HP бойцов для расчёта ранений
  (for-each (lambda (u)
              (let ((sol (table-get u "soldier" #f)))
                (if (and sol (table-get u "alive" #f))
                    (table-set! sol "last-hp" (table-get u "hp" 0)))))
            *b-units*)
  (roster-mark-wounded!)
  #t)

(define (b-check-end!)
  (cond ((= (b-side-alive 'alien) 0)
         (set! *b-over* 'win)
         (b-finish-roster!)
         (roster-after-battle! (b-side-alive 'xcom) (b-side-alive 'xcom)))
        ((= (b-side-alive 'xcom) 0)
         (set! *b-over* 'lose)
         (b-finish-roster!)
         (roster-after-battle! 0 0))
        (else #f)))

(define (battle-end-turn!)
  ;; ход пришельцев целиком, затем снова ход игрока (TU восстанавливаются)
  (if *b-over* #f
      (begin
        (b-ai-step!)
        (b-smoke-step!)
        (b-check-end!)
        (if (not *b-over*)
            (begin
              (for-each (lambda (u)
                          (if (table-get u "alive" #f)
                              (table-set! u "tu" (table-get u "maxtu" 0))))
                        *b-units*)
              (set! *b-turn* 'xcom)
              (b-next-player-unit!)))
        #t)))


;; ——— авто-режим (для headless-проверки и демо): обе стороны действуют как ИИ ———
(define (b-ai-target-of a enemy-side)
  (let ((tgt #f) (best 999))
    (for-each (lambda (u)
                (if (eq? (table-get u "side" 'x) enemy-side)
                    (let ((d (+ (abs (- (table-get u "x" 0) (table-get a "x" 0)))
                                (abs (- (table-get u "y" 0) (table-get a "y" 0))))))
                      (if (< d best) (begin (set! best d) (set! tgt u))))))
              (b-alive-units))
    tgt))

(define (b-ai-act-one a enemy-side)
  (let ((tgt (b-ai-target-of a enemy-side)))
    (if (not tgt) #f
        (if (and (b-los? (table-get a "x" 0) (table-get a "y" 0)
                         (table-get tgt "x" 0) (table-get tgt "y" 0))
                 (>= (table-get a "tu" 0) (table-get a "tu-cost" 25)))
            (begin (b-shoot! a tgt) #t)
            (let* ((dx (- (table-get tgt "x" 0) (table-get a "x" 0)))
                   (dy (- (table-get tgt "y" 0) (table-get a "y" 0)))
                   (mx (if (> (abs dx) (abs dy)) (if (> dx 0) 1 -1) 0))
                   (my (if (= mx 0) (if (> dy 0) 1 -1) 0))
                   (nx (+ (table-get a "x" 0) mx))
                   (ny (+ (table-get a "y" 0) my)))
              (if (and (not (b-wall? nx ny)) (not (b-unit-at nx ny)))
                  (begin
                    (table-set! a "x" nx)
                    (table-set! a "y" ny)
                    (table-set! a "tu" (- (table-get a "tu" 0) 4))
                    #t)
                  #f))))))

(define (b-ai-side! side enemy-side)
  (let ((units (filter (lambda (u) (eq? (table-get u "side" 'x) side)) (b-alive-units))))
    (for-each
     (lambda (a)
       (let ((steps 0) (acted #t))
         (while (and acted (< steps 10) (>= (table-get a "tu" 0) 4))
           (set! acted (b-ai-act-one a enemy-side))
           (set! steps (+ steps 1)))))
     units)))

(define (b-auto-xcom!) (b-ai-side! 'xcom 'alien))

(define (b-auto-battle! max-turns)
  ;; прогон боя без игрока: обе стороны ИИ, до результата
  (let ((t 0))
    (while (and (not *b-over*) (< t max-turns))
      (b-auto-xcom!)
      (b-check-end!)
      (if (not *b-over*) (battle-end-turn!))
      (set! t (+ t 1)))
    *b-over*))

;; ——— инварианты боя ———
(define (battle-check)
  (let ((fails 0) (hp-ok #t) (tu-ok #t) (pos-ok #t))
    (for-each
     (lambda (u)
       (let ((hp (table-get u "hp" 0)) (tu (table-get u "tu" 0))
             (x (table-get u "x" 0)) (y (table-get u "y" 0)))
         (if (> hp (table-get u "maxhp" 0)) (set! hp-ok #f))
         (if (or (< tu 0) (> tu (table-get u "maxtu" 0))) (set! tu-ok #f))
         (if (or (< x 0) (>= x *b-w*) (< y 0) (>= y *b-h*)) (set! pos-ok #f))))
     *b-units*)
    (if hp-ok #f (set! fails (+ fails 1)))
    (if tu-ok #f (set! fails (+ fails 1)))
    (if pos-ok #f (set! fails (+ fails 1)))
    fails))
