;; geoscape.lisp — ГЕЙОСКЕЙП X-COM на rlisp-engine
;;
;; Что на экране: карта мира (Natural Earth, public domain), зоны стран OpenXcom,
;; метки стран по удовлетворённости, НЛО пришельцев, база X-COM, панель совета,
;; журнал событий, скорость времени.
;;
;; Модель мира — assets/lisp/world/world_ox.lisp (правила из настоящих .rul OpenXcom).
;; Управление: TAB — выбор страны, S — шпионаж, I — перехват, F — подкуп фракции,
;;             G — торговый пакт с выбранной страной, SPACE — пауза, 1/2/3 — скорость.

(load "assets/lisp/core.lisp")
(load "assets/lisp/font.lisp")
(load "assets/lisp/graphics.lisp")
(load "assets/lisp/textures.lisp")
(load "assets/lisp/input.lisp")
(load "assets/lisp/world/world_ox.lisp")
(load "assets/lisp/world/music.lisp")
(load "assets/lisp/world/ui.lisp")

;; ─────────────────────────── состояние экрана ───────────────────────────

(define *map-tex* 0)
(define *pan* 0.0)
(define *sel* 0)
(define *paused* #f)
(define *days-per-sec* 1.0)
(define *accum* 0.0)
(define *frame* 0)
(define *last-input-frame* 0)
(define *screen* 'menu)         ;; 'menu | geo | research | agencies | base | battle | manuf | paedia | roster | stores
(define *rsel* 0)
(define *rscroll* 0)
(define *rfilter* 'avail)       ;; 'avail | 'all
(define *toast* "")
(define *toast-until* 0)
(define *seed* 20261201)

(window-create 320 240 "X-COM :: rlisp-engine")
(set! *screen-w* 320)
(set! *screen-h* 240)

(define (set-toast! text)
  (set! *toast* text)
  (set! *toast-until* (+ *frame* 90)))

;; ─────────────────────────── проекция ───────────────────────────

;; OpenXcom: lon 0..360, lat отрицательный = север. Карта: 320x160, север вверху.
(define (lon->x lon)
  (mod (+ (* (/ (+ lon 180.0) 360.0) 320.0) (- 320.0 *pan*)) 320.0))
(define (lat->y lat)
  (* (/ (+ 90.0 (+ 0.0 lat)) 180.0) 160.0))

(define *rlist-cache* '())
(define *rlist-key* "")

(define (research-list)
  ;; кэш: пересчёт только при смене фильтра или числа открытий
  (let ((key (string-append (if (eq? *rfilter* 'avail) "a" "b")
                            (number->string (stat "research_done")))))
    (if (string=? key *rlist-key*)
        *rlist-cache*
        (let ((out '()))
          (for-each
           (lambda (name)
             (if (or (eq? *rfilter* 'all) (research-available? name))
                 (set! out (cons name out))))
           *research-names*)
          (set! *rlist-cache* (reverse out))
          (set! *rlist-key* key)
          *rlist-cache*))))

(define (research-row-name name)
  (table-get *research-disp* name name))

(define (country-selected)
  (let ((n (length *countries*)))
    (if (= n 0) #f (nth *countries* (mod *sel* n)))))

(define (str-cut s n)
  (if (<= (string-length s) n) s
      (let ((out "") (i 0))
        (while (< i n)
          (set! out (string-append out (string-at s i)))
          (set! i (+ i 1)))
        out)))

(define (id-upper c)
  (let* ((s (table-get c "id" "?")) (out "") (i 0))
    (while (< i (string-length s))
      (set! out (string-append out (upcase-char (string-at s i))))
      (set! i (+ i 1)))
    out))

(define (upcase-char ch)
  (cond ((string=? ch "a") "A") ((string=? ch "b") "B") ((string=? ch "c") "C")
        ((string=? ch "d") "D") ((string=? ch "e") "E") ((string=? ch "f") "F")
        ((string=? ch "g") "G") ((string=? ch "h") "H") ((string=? ch "i") "I")
        ((string=? ch "j") "J") ((string=? ch "k") "K") ((string=? ch "l") "L")
        ((string=? ch "m") "M") ((string=? ch "n") "N") ((string=? ch "o") "O")
        ((string=? ch "p") "P") ((string=? ch "q") "Q") ((string=? ch "r") "R")
        ((string=? ch "s") "S") ((string=? ch "t") "T") ((string=? ch "u") "U")
        ((string=? ch "v") "V") ((string=? ch "w") "W") ((string=? ch "x") "X")
        ((string=? ch "y") "Y") ((string=? ch "z") "Z") ((string=? ch "_") " ")
        (else ch)))

(define (fmtk v) (number->string (floor (/ (+ 0.0 v) 1000.0))))

(define (date-string)
  (let* ((d *day*)
         (y (+ 2026 (floor (/ d 360.0))))
         (rest (mod d 360))
         (m (+ 1 (floor (/ rest 30.0))))
         (day (+ 1 (mod rest 30))))
    (string-append (number->string y) "-"
                   (if (< m 10) "0" "") (number->string m) "-"
                   (if (< day 10) "0" "") (number->string day))))

;; ─────────────────────────── инициализация мира ───────────────────────────

(ox-world-new *seed*)
(set! *map-tex* (texture-load "assets/geoscape/map.png"))
(set-toast! (string-append "МИР ЗАГРУЖЕН " (number->string (length *countries*)) " СТРАН"))


;; ─────────────────────────── мышь ───────────────────────────

;; ближайшая метка страны в радиусе 14 px (карта 320x160)
(define (country-at mx my)
  (let ((best #f) (bd 14.0))
    (each-country
     (lambda (c)
       (let* ((cx (lon->x (table-get c "lon" 0.0)))
              (cy (lat->y (table-get c "lat" 0.0)))
              (d (+ (abs (- cx mx)) (abs (- cy my)))))
         (if (< d bd)
             (begin (set! bd d) (set! best c))))))
    best))

(define (in-rect? mx my x y w h)
  (and (>= mx x) (< mx (+ x w)) (>= my y) (< my (+ y h))))

(define *b-site* #f)
(define *b-mode* 'shoot)   ;; 'shoot | 'grenade
(define *b-defense* #f)    ;; бой за базу X-COM

(define (base-defense-start!)
  (set! *b-defense* #t)
  (set! *b-site* #f)
  (set! *b-biome-hint* "XBASE")
  (set! *b-ufo-hint* "")
  (battle-load-art!)
  (battle-new 77)
  (set! *screen* 'battle)
  (b-camera-follow!)
  (music-start! "battle")
  (b-camera-follow!)
  (set! *b-mode* 'shoot)
  (set-toast! "ЗАЩИТА БАЗЫ X-COM"))

(define (base-defense-result! won)
  ;; провал обороны: теряем постройку и деньги
  (if (not won)
      (let ((cell (first-built-cell)))
        (if cell
            (begin
              (table-set! *base* cell #f)
              (log! "ПОСТРОЙКА РАЗРУШЕНА ПРИШЕЛЬЦАМИ")
              (base-stats!)))
        (table-set! *xcom* "treasury"
                    (* 0.85 (table-get *xcom* "treasury" 0.0)))
        (log! "БАЗА РАЗГРАБЛЕНА: −15% казны"))
      (begin
        (table-set! *xcom* "score" (+ (table-get *xcom* "score" 0) 60))
        (log! "БАЗА ОТБИТА: +60 очков")))
  (set! *base-alarm* #f)
  (set! *b-defense* #f)
  #t)

(define (first-built-cell)
  (let ((i 0) (found #f))
    (while (and (< i (* *base-w* *base-h*)) (not found))
      (let ((c (base-cell i)))
        (if (and c (not (string=? (nth c 0) "ACCESS_LIFT"))) (set! found i)))
      (set! i (+ i 1)))
    found))

(define (launch-site! st)
  (set! *b-site* st)
  (set! *b-biome-hint* (biome-for-site st))
  (set! *b-ufo-hint* (nth st 1))
  (battle-load-art!)
  (battle-new (site-aliens st))
  (set! *screen* 'battle)
  (music-start! "battle")
  (b-camera-follow!)
  (set! *b-mode* 'shoot)
  (set-toast! "БОЙ НА ОБЪЕКТЕ"))

(define (menu-click!)
  ;; координаты ДОЛЖНЫ совпадать с draw-menu: кнопки 34..286, y = 56 + j*22, h 16
  (let ((mx (mouse-x)) (my (mouse-y)) (j 0) (hit -1))
    (for-each (lambda (txt)
                (let ((y (+ 56 (* j 22))))
                  (if (and (>= mx 34) (< mx 286) (>= my y) (< my (+ y 16)))
                      (set! hit j)))
                (set! j (+ j 1)))
              (menu-items))
    (if (>= hit 0) (menu-activate! hit) #f)))

(define (handle-click!)
  (let ((mx (mouse-x)) (my (mouse-y)))
    (cond
     ;; личный состав: найм, выбор бойца, смена оружия
     ((eq? *screen* 'roster)
      (cond
       ((in-rect? mx my 8 186 130 14) (set-toast! (roster-hire!)))
       ((and (>= my 25) (< my 145))
        (let ((j (clamp (floor (/ (- my 26) 10)) 0 (- (length *roster*) 1))))
          (set! *r-sel* j)
          (if (>= mx 252)
              (let ((sol (nth *roster* j)))
                (if sol (set-toast! (string-append "ОРУЖИЕ: " (weapon-short (soldier-cycle-weapon! sol)))))))))
       (else #f)))
     ;; склад: допрос и заказ изделия
     ((eq? *screen* 'stores)
      (cond
       ((in-rect? mx my 4 30 110 13) (set-toast! (xcom-interrogate!)))
       ((and (>= mx 4) (< mx 196) (>= my 56) (< my 172))
        (let ((j (clamp (floor (/ (- my 60) 8)) 0 (- (length *mids*) 1))))
          (set-toast! (order-item! (nth *mids* j) 1))))
       (else #f)))
     ;; производство: строка списка / кнопка СТРОИТЬ
     ((eq? *screen* 'manuf)
      (cond
       ((and (>= mx 2) (< mx 202) (>= my 25) (< my 170))
        (set! *m-sel* (clamp (floor (/ (- my 26) 8)) 0 (- (length *mids*) 1))))
       ((in-rect? mx my 208 184 108 14)
        (set-toast! (manuf-start! (nth *mids* *m-sel*) 1)))
       (else #f)))
     ;; UFOpaedia: выбор статьи
     ((eq? *screen* 'paedia)
      (if (and (>= mx 2) (< mx 152) (>= my 19) (< my 100))
          (set! *p-sel* (clamp (floor (/ (- my 20) 9)) 0 8))
          #f))
     ;; экран боя: юнит/клетка/кнопка конца хода
     ((eq? *screen* 'battle)
      (cond
       ((in-rect? mx my 204 190 110 14)
        (battle-end-turn!))
       ((and (>= mx 8) (< mx 200) (>= my 24) (< my 216))
        (let* ((iso (b-screen->tile mx my))
               (gx (car iso))
               (gy (cadr iso))
               (u (b-unit-at gx gy))
               (sel (nth *b-units* *b-sel*)))
          (cond
           ((and sel (eq? *b-mode* 'grenade))
            (set-toast! (b-grenade! sel gx gy))
            (set! *b-mode* 'shoot))
           ((and u (eq? (table-get u "side" 'x) 'xcom))
            (let ((i 0))
              (for-each (lambda (v) (if (eq? v u) (set! *b-sel* i)) (set! i (+ i 1)))
                        *b-units*)))
           ((and u sel)
            (set-toast! (b-shoot! sel u)))
           (sel
            (let ((dx (- gx (table-get sel "x" 0)))
                  (dy (- gy (table-get sel "y" 0))))
              (if (and (<= (abs dx) 1) (<= (abs dy) 1))
                  (set-toast! (b-move! sel dx dy))
                  (set-toast! "ТОЛЬКО НА КЛЕТКУ РЯДОМ")))))
          (b-check-end!)))
       (else #f)))
     ;; экран базы: клетка сетки, строка каталога, кнопки
     ((eq? *screen* 'base)
      (cond
       ((and (>= mx 8) (< mx 128) (>= my 22) (< my 142))
        (set! *base-cursor* (+ (* (floor (/ (- my 22) 20)) 6)
                               (floor (/ (- mx 8) 20)))))
       ((and (>= mx 134) (< mx 318) (>= my 18)
             (< my (+ 26 (* 8 (length *fac-ids*)))))
        (set! *base-build-i* (clamp (floor (/ (- my 26) 8)) 0 (- (length *fac-ids*) 1))))
       ((in-rect? mx my 136 196 84 12)
        (set-toast! (base-build! *base-cursor* (nth *fac-ids* *base-build-i*))))
       ((in-rect? mx my 226 196 92 12)
        (set-toast! (base-demolish! *base-cursor*)))
       (else #f)))
     ((eq? *screen* 'agencies) #f)
     ;; экран исследований: клик по строке выбирает тему
     ((eq? *screen* 'research)
      (if (and (>= my 18) (< my 178))
          (let* ((i (floor (/ (- my 18) 8)))
                 (lst (research-list))
                 (n (length lst)))
            (if (< (+ *rscroll* i) n)
                (set! *rsel* (+ *rscroll* i))
                #f))
          #f))
     ;; кнопки нижней панели
     ((and (>= my 206) (< my 218))
      (cond
       ((in-rect? mx my 3 206 58 12)
        (set! *sel* (mod (+ *sel* 1) (length *countries*))))
       ((in-rect? mx my 64 206 58 12)
        (set-toast! (xcom! 'spy (table-get (country-selected) "id" "usa"))))
       ((in-rect? mx my 125 206 58 12)
        (set-toast! (xcom! 'intercept)))
       ((in-rect? mx my 186 206 58 12)
        (set-toast! (xcom! 'fund-faction (table-get (country-selected) "id" "usa") 50.0)))
       ((in-rect? mx my 247 206 58 12)
        (set-toast! (xcom! 'trade-deal "usa" (table-get (country-selected) "id" "usa"))))
       (else #f)))
     ;; карта: клик по НЛО — выбор для перехвата, иначе по стране
     ((< my 160)
      (let ((si (site-at mx my)))
        (if (>= si 0)
            (begin
              (set! *site-sel* si)
              (set-toast! (string-append (site-title (nth (nth *sites* si) 0)) " — G ВЫЛЕТ")))
          (let ((ui (ufo-at mx my)))
        (if (>= ui 0)
            (begin
              (set! *ufo-sel* ui)
              (set-toast! (string-append "НЛО: " (nth (nth (nth *ufos* ui) 0) 0) " — F ПЕРЕХВАТ")))
            (let ((c (country-at mx my)))
              (if c
                  (begin
                    (set! *sel* (table-get c "i" 0))
                    (set-toast! (string-append "ВЫБРАНО: " (id-upper c)))))))))))
     (else #f))))

(define (update-menu!)
  (music-step!)
  (poll-input)
  (if (consume-click!) (menu-click!) #f)
  (if (or (key-pressed? "s") (key-pressed? "down"))
      (set! *menu-sel* (mod (+ *menu-sel* 1) 4)))
  (if (or (key-pressed? "w") (key-pressed? "up"))
      (set! *menu-sel* (mod (+ *menu-sel* 3) 4)))
  (if (key-pressed? "space") (menu-activate! *menu-sel*))
  (set! *frame* (+ *frame* 1))
  #t)

(define (update dt)
  (if (eq? *screen* 'menu)
      (begin (music-start! "menu") (update-menu!))
      (update-game dt)))

(define (update-game dt)
  (music-step!)
  ;; hot-reload пересобирает окружение и обнуляет мир: пересоздаём, иначе
  ;; мод на пустом списке стран = деление на ноль (кадр 435 в прогоне)
  (if (or (not (defined? '*countries*)) (= (length *countries*) 0))
      (begin
        (ox-world-new *seed*)
        (set! *sel* 0)
        (set! *screen* 'geo)
        (set! *map-tex* (texture-load "assets/geoscape/map.png"))
        (set-toast! (string-append "МИР ГОТОВ: " (number->string (length *countries*)) " СТРАН"))))
  (poll-input)
  (if (and (eq? *screen* 'geo) *globe-mode*) (globe-step!) #f)
  (if (consume-click!) (handle-click!) #f)
  ;; объект: бой закончился — начисляем итог один раз
  (if (and (eq? *screen* 'battle) *b-defense* *b-over*)
      (let ((won (eq? *b-over* 'win)))
        (base-defense-result! won)
        (set! *screen* 'geo)
        (set-toast! (if won "БАЗА ОТБИТА" "БАЗА РАЗГРАБЛЕНА"))))
  (if (and (eq? *screen* 'battle) *b-site* *b-over*)
      (let ((won (eq? *b-over* 'win)))
        (site-resolve! *b-site* won)
        (set! *b-site* #f)
        (set! *screen* 'geo)
        (set-toast! (if won "ОБЪЕКТ ЗАЧИЩЕН: ТРОФЕИ И ОЧКИ" "ОТСТУПЛЕНИЕ: ОБЪЕКТ ОСТАЛСЯ"))))
  (set! *frame* (+ *frame* 1))
  ;; экран исследований
  (if (and (eq? *screen* 'roster) (key-pressed? "h"))
      (set-toast! (roster-hire!))
      #f)
  (if (and (eq? *screen* 'geo) (key-pressed? "n"))
      (set-toast! (music-toggle!))
      #f)
  (if (key-pressed? "m")
      (begin
        (set! *screen* (if (eq? *screen* 'manuf) 'geo 'manuf))
        (set! *last-input-frame* *frame*)
        (set-toast! (if (eq? *screen* 'manuf) "ПРОИЗВОДСТВО" "КАРТА МИРА"))))
  ;; камера в бою: WASD/стрелки водят вид, C — к выбранному бойцу
  (if (eq? *screen* 'battle)
      (begin
        (if (key-down? "a") (set! *b-cam-x* (+ *b-cam-x* 6)))
        (if (key-down? "d") (set! *b-cam-x* (- *b-cam-x* 6)))
        (if (key-down? "w") (set! *b-cam-y* (+ *b-cam-y* 4)))
        (if (key-down? "s") (set! *b-cam-y* (- *b-cam-y* 4)))
        (if (key-pressed? "c") (b-camera-follow!)))
      #f)
  (if (and (eq? *screen* 'battle) (key-pressed? "z"))
      (let ((sel (nth *b-units* *b-sel*)))
        (if sel
            (let ((tgt #f))
              (for-each (lambda (u)
                          (if (and (not tgt) (table-get u "alive" #f)
                                   (eq? (table-get u "side" 'x) 'alien)
                                   (<= (abs (- (table-get u "x" 0) (table-get sel "x" 0))) 1)
                                   (<= (abs (- (table-get u "y" 0) (table-get sel "y" 0))) 1))
                              (set! tgt u)))
                        *b-units*)
              (if tgt (set-toast! (b-stun! sel tgt)) (set-toast! "РЯДОМ НЕТ ПРИШЕЛЬЦА"))))
            #f)
      #f)
  (if (and (eq? *screen* 'battle) (key-pressed? "x"))
      (begin (set! *b-mode* (if (eq? *b-mode* 'grenade) 'shoot 'grenade))
             (set-toast! (if (eq? *b-mode* 'grenade) "РЕЖИМ: ГРАНАТА" "РЕЖИМ: ОГОНЬ"))))
  (if (and (eq? *screen* 'geo) (key-pressed? "y"))
      (begin
        (set! *last-input-frame* *frame*)
        (if *base-alarm*
            (base-defense-start!)
            (set-toast! "ТРЕВОГИ НЕТ"))))
  (if (key-pressed? "g")
      (begin
        (set! *last-input-frame* *frame*)
        (let ((st (site-selected)))
          (if st
              (launch-site! st)
              (set-toast! "ОБЪЕКТ НЕ ВЫБРАН (КЛИК ПО МЕТКЕ)")))))
  (if (key-pressed? "f")
      (begin
        (set! *last-input-frame* *frame*)
        (let ((u (ufo-selected)))
          (set-toast! (if u
                          (string-append "ПЕРЕХВАТ: " (intercept-start! u))
                          "НЛО НЕ ВЫБРАНО (КЛИК ПО МЕТКЕ)")))))
  (if (key-pressed? "k")
      (begin (set-toast! (w-save "saves/xcom.json")) (set! *last-input-frame* *frame*)))
  (if (key-pressed? "l")
      (begin (set-toast! (w-load "saves/xcom.json"))
             (set! *last-input-frame* *frame*)))
  (if (key-pressed? "i")
      (begin
        (set! *screen* (if (eq? *screen* 'stores) 'geo 'stores))
        (set! *last-input-frame* *frame*)
        (set-toast! (if (eq? *screen* 'stores) "СКЛАД" "КАРТА МИРА"))))
  (if (key-pressed? "p")
      (begin
        (set! *screen* (if (eq? *screen* 'roster) 'geo 'roster))
        (set! *last-input-frame* *frame*)
        (set-toast! (if (eq? *screen* 'roster) "ЛИЧНЫЙ СОСТАВ" "КАРТА МИРА"))))
  (if (key-pressed? "u")
      (begin
        (set! *screen* (if (eq? *screen* 'paedia) 'geo 'paedia))
        (set! *last-input-frame* *frame*)
        (set-toast! (if (eq? *screen* 'paedia) "UFOPAEDIA" "КАРТА МИРА"))))
  (if (key-pressed? "t")
      (begin
        (if (not (eq? *screen* 'battle))
            (begin
              (set! *b-biome-hint* (biome-name->id (nth *biomes* (mod *day* (length *biomes*)))))
              (set! *b-ufo-hint* "")
              (battle-load-art!)
              (battle-new *day*)
              (set! *b-sel* 0)
              (b-camera-follow!)))
        (set! *screen* (if (eq? *screen* 'battle) 'geo 'battle))
        (set! *last-input-frame* *frame*)
        (set-toast! (if (eq? *screen* 'battle) "БОЙ" "КАРТА МИРА"))))
  (if (and (eq? *screen* 'battle) (key-pressed? "space"))
      (battle-end-turn!)
      #f)
  (if (key-pressed? "b")
      (begin
        (set! *screen* (if (eq? *screen* 'base) 'geo 'base))
        (set! *last-input-frame* *frame*)
        (set-toast! (if (eq? *screen* 'base) "БАЗА" "КАРТА МИРА"))))
  (if (key-pressed? "x")
      (if (eq? *screen* 'base)
          (set-toast! (base-demolish! *base-cursor*))
          #f))
  (if (key-pressed? "o")
      (begin
        (set! *screen* (if (eq? *screen* 'agencies) 'geo 'agencies))
        (set! *last-input-frame* *frame*)
        (set-toast! (if (eq? *screen* 'agencies) "АГЕНТСТВА" "КАРТА МИРА"))))
  (if (key-pressed? "r")
      (begin
        (set! *screen* (if (eq? *screen* 'geo) 'research 'geo))
        (set! *last-input-frame* *frame*)
        (set-toast! (if (eq? *screen* 'research) "ИССЛЕДОВАНИЯ" "КАРТА МИРА"))))
  (if (eq? *screen* 'research)
      (begin
        (if (key-pressed? "w")
            (begin (set! *rsel* (max 0 (- *rsel* 1))) (set! *last-input-frame* *frame*)))
        (if (key-pressed? "s")
            (begin (set! *rsel* (+ *rsel* 1)) (set! *last-input-frame* *frame*)))
        (if (key-pressed? "a")
            (begin (set! *rfilter* (if (eq? *rfilter* 'avail) 'all 'avail))
                   (set! *rsel* 0) (set! *last-input-frame* *frame*)))
        (if (key-pressed? "enter")
            (let ((lst (research-list)))
              (if (> (length lst) 0)
                  (set-toast! (string-append "СТАРТ: "
                                             (xcom! 'research (nth lst (mod *rsel* (length lst))))))))
            #f))
      #f)
  (if (key-pressed? "tab")
      (begin (set! *sel* (mod (+ *sel* 1) (length *countries*)))
             (set! *last-input-frame* *frame*)))
  (if (key-pressed? "space")
      (begin (set! *paused* (not *paused*))
             (set! *last-input-frame* *frame*)
             (set-toast! (if *paused* "ПАУЗА" "ВРЕМЯ ИДЁТ"))))
  (if (key-pressed? "1") (begin (set! *days-per-sec* 1.0) (set-toast! "СКОРОСТЬ 1 ДЕНЬ В СЕК")))
  (if (key-pressed? "2") (begin (set! *days-per-sec* 3.0) (set-toast! "СКОРОСТЬ 3 ДНЯ В СЕК")))
  (if (key-pressed? "3") (begin (set! *days-per-sec* 7.0) (set-toast! "СКОРОСТЬ 7 ДНЕЙ В СЕК")))
  (if (key-pressed? "a") (set! *pan* (mod (+ *pan* 8.0) 320.0)))
  (if (key-pressed? "d") (set! *pan* (mod (+ *pan* 312.0) 320.0)))
  (if (key-pressed? "s")
      (begin (set-toast! (string-append "ШПИОНАЖ: " (xcom! 'spy (table-get (country-selected) "id" "usa"))))
             (set! *last-input-frame* *frame*)))
  (if (key-pressed? "i")
      (begin (set-toast! (string-append "ПЕРЕХВАТ: " (xcom! 'intercept)))
             (set! *last-input-frame* *frame*)))
  ;; камера в бою: WASD/стрелки водят вид, C — к выбранному бойцу
  (if (eq? *screen* 'battle)
      (begin
        (if (key-down? "a") (set! *b-cam-x* (+ *b-cam-x* 6)))
        (if (key-down? "d") (set! *b-cam-x* (- *b-cam-x* 6)))
        (if (key-down? "w") (set! *b-cam-y* (+ *b-cam-y* 4)))
        (if (key-down? "s") (set! *b-cam-y* (- *b-cam-y* 4)))
        (if (key-pressed? "c") (b-camera-follow!)))
      #f)
  (if (and (eq? *screen* 'battle) (key-pressed? "z"))
      (let ((sel (nth *b-units* *b-sel*)))
        (if sel
            (let ((tgt #f))
              (for-each (lambda (u)
                          (if (and (not tgt) (table-get u "alive" #f)
                                   (eq? (table-get u "side" 'x) 'alien)
                                   (<= (abs (- (table-get u "x" 0) (table-get sel "x" 0))) 1)
                                   (<= (abs (- (table-get u "y" 0) (table-get sel "y" 0))) 1))
                              (set! tgt u)))
                        *b-units*)
              (if tgt (set-toast! (b-stun! sel tgt)) (set-toast! "РЯДОМ НЕТ ПРИШЕЛЬЦА"))))
            #f)
      #f)
  (if (and (eq? *screen* 'battle) (key-pressed? "x"))
      (begin (set! *b-mode* (if (eq? *b-mode* 'grenade) 'shoot 'grenade))
             (set-toast! (if (eq? *b-mode* 'grenade) "РЕЖИМ: ГРАНАТА" "РЕЖИМ: ОГОНЬ"))))
  (if (and (eq? *screen* 'geo) (key-pressed? "y"))
      (begin
        (set! *last-input-frame* *frame*)
        (if *base-alarm*
            (base-defense-start!)
            (set-toast! "ТРЕВОГИ НЕТ"))))
  (if (key-pressed? "g")
      (begin
        (set! *last-input-frame* *frame*)
        (let ((st (site-selected)))
          (if st
              (launch-site! st)
              (set-toast! "ОБЪЕКТ НЕ ВЫБРАН (КЛИК ПО МЕТКЕ)")))))
  (if (key-pressed? "f")
      (begin (set-toast! (string-append "ФРАКЦИЯ: " (xcom! 'fund-faction (table-get (country-selected) "id" "usa") 50.0)))
             (set! *last-input-frame* *frame*)))
  ;; камера в бою: WASD/стрелки водят вид, C — к выбранному бойцу
  (if (eq? *screen* 'battle)
      (begin
        (if (key-down? "a") (set! *b-cam-x* (+ *b-cam-x* 6)))
        (if (key-down? "d") (set! *b-cam-x* (- *b-cam-x* 6)))
        (if (key-down? "w") (set! *b-cam-y* (+ *b-cam-y* 4)))
        (if (key-down? "s") (set! *b-cam-y* (- *b-cam-y* 4)))
        (if (key-pressed? "c") (b-camera-follow!)))
      #f)
  (if (and (eq? *screen* 'battle) (key-pressed? "z"))
      (let ((sel (nth *b-units* *b-sel*)))
        (if sel
            (let ((tgt #f))
              (for-each (lambda (u)
                          (if (and (not tgt) (table-get u "alive" #f)
                                   (eq? (table-get u "side" 'x) 'alien)
                                   (<= (abs (- (table-get u "x" 0) (table-get sel "x" 0))) 1)
                                   (<= (abs (- (table-get u "y" 0) (table-get sel "y" 0))) 1))
                              (set! tgt u)))
                        *b-units*)
              (if tgt (set-toast! (b-stun! sel tgt)) (set-toast! "РЯДОМ НЕТ ПРИШЕЛЬЦА"))))
            #f)
      #f)
  (if (and (eq? *screen* 'battle) (key-pressed? "x"))
      (begin (set! *b-mode* (if (eq? *b-mode* 'grenade) 'shoot 'grenade))
             (set-toast! (if (eq? *b-mode* 'grenade) "РЕЖИМ: ГРАНАТА" "РЕЖИМ: ОГОНЬ"))))
  (if (and (eq? *screen* 'geo) (key-pressed? "y"))
      (begin
        (set! *last-input-frame* *frame*)
        (if *base-alarm*
            (base-defense-start!)
            (set-toast! "ТРЕВОГИ НЕТ"))))
  (if (key-pressed? "g")
      (begin (set-toast! (string-append "ПАКТ: " (xcom! 'trade-deal "usa" (table-get (country-selected) "id" "usa"))))
             (set! *last-input-frame* *frame*)))
  ;; авто-демонстрация ОТКЛЮЧЕНА: раньше через 4 секунды без ввода игра сама
  ;; переключала выбранную страну и экраны (мешало играть). Оставлено выключенным.
  (if (> (- *frame* *last-input-frame*) 100000000)
      (begin
        (if (= (mod *frame* 90) 0)
            (set! *sel* (mod (+ *sel* 1) (length *countries*))))
        (if (= (mod *frame* 420) 0)
            (begin
              (set! *screen* (cond ((eq? *screen* 'geo) 'research)
                                   ((eq? *screen* 'research) 'agencies)
                                   ((eq? *screen* 'agencies) 'base)
                                   (else 'geo)))
              (set-toast! (cond ((eq? *screen* 'research) "ИССЛЕДОВАНИЯ")
                                ((eq? *screen* 'agencies) "АГЕНТСТВА")
                                ((eq? *screen* 'base) "БАЗА")
                                (else "КАРТА МИРА")))))
        (if (and (eq? *screen* 'research) (= (mod *frame* 45) 0))
            (set! *rsel* (+ *rsel* 1)))))
  ;; время
  (if (not *paused*)
      (begin
        (set! *accum* (+ *accum* (* dt *days-per-sec*)))
        ;; бюджет на кадр: 8 мс; день идёт шагами, такт не проваливает кадр
        (let ((guard 0))
          (while (and (>= *accum* 1.0) (< guard 2))
            (if (w-tick-step!) (set! *accum* (- *accum* 1.0)) #f)
            (set! guard (+ guard 1)))))))

;; ─────────────────────────── рисование ───────────────────────────

(define (draw-map)
  ;; карта с гориз. прокруткой: два блита для заворота через 180-й меридиан
  (gpu-blit-tex *map-tex* (- 0.0 *pan*) 0 0.5)
  (gpu-blit-tex *map-tex* (- 320.0 *pan*) 0 0.5)
  ;; затемнение полюсов
  (gpu-fill-rect-a 0 0 320 10 0.0 0.0 0.05 0.55)
  (gpu-fill-rect-a 0 150 320 10 0.0 0.0 0.05 0.55)
  ;; ночная сторона: полоса, ползущая по карте с ходом времени
  (let ((nx (mod (+ (* *day* 10) 40) 320)))
    (gpu-fill-rect-a nx 0 60 160 0.0 0.0 0.10 0.35)
    (gpu-fill-rect-a (+ nx 60) 0 12 160 0.0 0.0 0.10 0.20))
  ;; заголовок
  (gpu-fill-rect 3 3 60 13 0.02 0.06 0.10)
  (gpu-fill-rect 3 3 60 1 0.20 0.55 0.75)
  (draw-text "X-COM" 6 7 2 (list 0.45 0.90 1.0)))

(define *ufo-sel* -1)

(define (ufo-selected)
  (if (and (>= *ufo-sel* 0) (< *ufo-sel* (length *ufos*)))
      (nth *ufos* *ufo-sel*)
      #f))

(define (draw-base-marker)
  ;; база X-COM на карте: маленький ромб с подписью
  (let ((x 150) (y 44))
    (gpu-fill-rect (- x 2) y 5 2 0.35 0.95 0.55)
    (gpu-fill-rect (- x 3) (+ y 2) 7 2 0.35 0.95 0.55)
    (gpu-fill-rect (- x 2) (+ y 4) 5 2 0.35 0.95 0.55)
    (gpu-fill-rect x (+ y 3) 1 1 1.0 1.0 1.0)
    (draw-text "БАЗА" (- x 8) (+ y 8) 1 (list 0.45 0.95 0.60))))

(define (draw-sites)
  (let ((i 0))
    (for-each
     (lambda (st)
       (let ((x (lon->x (nth st 3)))
             (y (lat->y (nth st 4)))
             (col (cond ((string=? (nth st 0) "terror") (list 1.0 0.35 0.85))
                        ((string=? (nth st 0) "landed") (list 0.55 0.65 1.0))
                        ((string=? (nth st 0) "alien_base") (list 0.75 0.35 1.0))
                        (else (list 1.0 0.80 0.25)))))
         (if (= i *site-sel*)
             (begin
               (gpu-fill-rect (- x 3) (- y 3) 9 9 (nth col 0) (nth col 1) (nth col 2))
               (gpu-fill-rect (- x 1) (- y 1) 5 5 1.0 1.0 1.0))
             (begin
               (gpu-fill-rect (- x 2) y 5 2 (nth col 0) (nth col 1) (nth col 2))
               (gpu-fill-rect (- x 1) (- y 2) 3 7 (nth col 0) (nth col 1) (nth col 2)))))
       (set! i (+ i 1)))
     *sites*)))

(define (draw-ufos)
  (let ((i 0))
    (for-each
     (lambda (u)
       (let ((x (lon->x (nth u 6)))
             (y (lat->y (nth u 7))))
         (if (= i *ufo-sel*)
             (begin
               (gpu-fill-rect (- x 2) (- y 2) 7 7 0.95 0.85 0.30)
               (gpu-fill-rect x y 3 3 1.0 1.0 0.85))
             (begin
               (gpu-fill-rect x y 3 3 1.0 0.25 0.2)
               (gpu-fill-rect (- x 1) (+ y 1) 5 1 1.0 0.55 0.35)
               (gpu-fill-rect (+ x 1) (- y 1) 1 5 1.0 0.55 0.35))))
       (set! i (+ i 1)))
     *ufos*)))

(define (ufo-at mx my)
  ;; ближайший НЛО в радиусе 8 px от клика
  (let ((i 0) (best -1) (bd 64))
    (for-each (lambda (u)
                (let ((dx (- mx (lon->x (nth u 6))))
                      (dy (- my (lat->y (nth u 7))))
                      (d (+ (* dx dx) (* dy dy))))
                  (if (< d bd) (begin (set! bd d) (set! best i))))
                (set! i (+ i 1)))
              *ufos*)
    best))

(define (sat-color c)
  (cond ((= (table-get c "satisfaction" 2) 3) (list 0.45 0.95 0.45))
        ((= (table-get c "satisfaction" 2) 2) (list 0.80 0.85 0.45))
        (else (list 0.95 0.40 0.35))))

(define (draw-countries)
  (let ((sel (country-selected)))
    (for-each
     (lambda (c)
       (let* ((x (lon->x (table-get c "lon" 0.0)))
              (y (lat->y (table-get c "lat" 0.0)))
              (col (sat-color c))
              (big (if (> (table-get c "fundingBase" 100) 250) 3 2)))
         (gpu-fill-rect (- x 1) (- y 1) big big (car col) (cadr col) (caddr col))
         (if (eq? c sel)
             (begin
               (gpu-fill-rect (- x 4) (- y 4) 8 1 1.0 1.0 1.0)
               (gpu-fill-rect (- x 4) (+ y 3) 8 1 1.0 1.0 1.0)
               (gpu-fill-rect (- x 4) (- y 4) 1 8 1.0 1.0 1.0)
               (gpu-fill-rect (+ x 3) (- y 4) 1 8 1.0 1.0 1.0)))))
     *countries*)))

(define (draw-base)
  ;; база X-COM — в США (как стартовая база OpenXcom)
  (let* ((c (cid "usa"))
         (x (lon->x (table-get c "lon" 0.0)))
         (y (lat->y (table-get c "lat" 0.0))))
    (gpu-fill-rect (- x 3) (- y 3) 7 7 0.15 0.85 1.0)
    (gpu-fill-rect (- x 2) (- y 2) 5 5 0.05 0.15 0.25)
    (gpu-fill-rect (- x 1) (- y 1) 3 3 0.55 0.95 1.0)))

(define (draw-threat-bar x y w)
  (let ((level (fclamp (/ (avg-alien) 100.0) 0.0 1.0))
        (cells 20))
    (dotimes (i cells)
      (let ((on (< (/ (+ i 1) (+ 0.0 cells)) level)))
        (gpu-fill-rect (+ x (* i 4)) y 3 4
                       (if on 0.95 0.15) (if on 0.35 0.18) (if on 0.25 0.10))))))

(define (avg-alien)
  (let ((s 0.0) (n 0))
    (for-each (lambda (c) (set! s (+ s (table-get c "alien" 5.0))) (set! n (+ n 1))) *countries*)
    (if (= n 0) 0.0 (/ s (+ 0.0 n)))))

(define (draw-panel)
  (let ((sel (country-selected)) (y 158))
    (ui-panel 0 y 320 82)
    (if (not sel)
        (begin
          (draw-text "МИР НЕ ЗАГРУЖЕН" 3 (+ y 6) 1 (list 1.0 0.6 0.4))
          (draw-text "ИДЁТ ПЕРЕСОЗДАНИЕ" 3 (+ y 14) 1 (list 0.8 0.8 0.6)))
        (begin
          ;; строка 1: дата, бюджет, НЛО
          (draw-text (string-append "XCOM " (date-string)
                                    "  FUND " (number->string (floor (table-get *xcom* "treasury" 0.0))) "K"
                                    "  IN " (number->string (floor (table-get *xcom* "income" 0.0))) "K/MO")
                     3 (+ y 3) 1 (list 0.65 0.90 1.0))
          (draw-text (string-append "UFO " (number->string (length *ufos*))
                                    "  SHOT " (number->string (stat "ufo_shot_by_country"))
                                    "  MISS " (number->string (stat "ufo_completed")))
                     3 (+ y 11) 1 (list 0.90 0.60 0.45))
          (draw-text (craft-status-line) 198 (+ y 38) 1 (list 0.55 0.88 0.95))
          (draw-threat-bar 250 (+ y 10) 20)
          (draw-text (string-append "SELECT: " (id-upper sel))
                     3 (+ y 22) 1 (list 1.0 1.0 0.55))
          (draw-text (if *paused* "PAUSED" (string-append "TIME " (number->string (floor *days-per-sec*)) " DAY/S"))
                     250 (+ y 22) 1 (if *paused* (list 1.0 0.6 0.3) (list 0.45 0.85 0.55)))
          (draw-text (string-append "FUND " (number->string (floor (/ (table-get sel "funding" 0) 1000.0))) "K"
                                    "  TECH " (number->string (floor (table-get sel "tech" 1.0)))
                                    "  INT " (number->string (table-get sel "interceptors" 1)))
                     3 (+ y 30) 1 (list 0.85 0.90 0.85))
          (draw-text (string-append "KILL " (number->string (table-get sel "ufoShot" 0))
                                    "/" (number->string (table-get sel "ufoSeen" 0))
                                    "  STAB " (number->string (floor (table-get sel "stability" 50.0)))
                                    "  ALIEN " (number->string (floor (table-get sel "alien" 5.0))))
                     112 (+ y 30) 1 (list 0.85 0.90 0.85))
          (let ((us (cid "usa")))
            (draw-text (string-append "REL USA " (number->string (floor (rel sel us)))
                                      "  TRADE " (fmtk (table-get sel "tradeVol" 0.0))
                                      "  SPIES " (number->string (floor (table-get sel "spies" 20.0))))
                       3 (+ y 38) 1 (list 0.70 0.80 0.70)))
          ;; кнопки (мышь: WASM-фасад; клавиши работают и нативно)
          (for-each
           (lambda (b)
             (let ((bx (car b)) (label (cadr b)))
               (gpu-fill-rect bx (+ y 46) 58 12 0.10 0.16 0.24)
               (gpu-fill-rect bx (+ y 46) 58 1 0.28 0.52 0.70)
               (draw-text label (+ bx 3) (+ y 50) 1 (list 0.75 0.88 0.95))))
           (list (list 3 "TAB SELECT") (list 64 "S SPY") (list 125 "I INTERCEPT")
                 (list 186 "F FACTION") (list 247 "G PACT")))
          (draw-text "SPACE PAUSE  1 2 3 SPEED  A D PAN  K SAVE  L LOAD"
                     3 (+ y 62) 1 (list 0.55 0.65 0.80))))))


;; ─────────────────────────── главное меню ───────────────────────────

(define *started* #f)
(define *difficulty* 3)          ;; 1..5
(define *menu-sel* 0)
(define *seed* 20261201)

(define (difficulty-name d)
  (cond ((= d 1) "НОВОБРАНЕЦ")
        ((= d 2) "ОПЫТНЫЙ")
        ((= d 3) "ВЕТЕРАН")
        ((= d 4) "ГЕНИЙ")
        ((= d 5) "СУПЕРМЕН")
        (else "ВЕТЕРАН")))

(define (menu-items)
  (list "НОВАЯ ИГРА"
        (string-append "СЛОЖНОСТЬ: " (difficulty-name *difficulty*))
        "ЗАГРУЗИТЬ СОХРАНЕНИЕ"
        "ВЫХОД"))

(define (menu-start-new!)
  (ox-world-new *seed*)
  (table-set! *xcom* "difficulty" *difficulty*)
  (set! *sel* 0)
  (set! *ufo-sel* -1)
  (set! *site-sel* -1)
  (set! *screen* 'geo)
  (music-start! "geo")
  (set! *started* #t)
  (set-toast! (string-append "НОВАЯ ИГРА: " (difficulty-name *difficulty*)
                             " · 16 СТРАН")))

(define (menu-load!)
  (let ((r (w-load "saves/xcom.json")))
    (if (string=? r "ОК")
        (begin
          (set! *started* #t)
          (set! *screen* 'geo)
          (set-toast! "СОХРАНЕНИЕ ЗАГРУЖЕНО"))
        (set-toast! "СОХРАНЕНИЙ НЕТ"))))

(define (menu-activate! i)
  (cond ((= i 0) (menu-start-new!))
        ((= i 1) (set! *difficulty* (if (>= *difficulty* 5) 1 (+ *difficulty* 1))))
        ((= i 2) (menu-load!))
        (else (set-toast! "ВЫХОД: ЗАКРОЙТЕ ОКНО"))))


;; ─────────────────────────── 3D-ГЛОБУС ───────────────────────────

(define *globe-mode* #f)
(define *globe-yaw* 0.6)
(define *globe-pitch* 0.30)
(define *globe-r* 96)

(define (globe-project lon lat)
  ;; широта/долгота → экран (та же математика, что в нативном globe-draw).
  ;; В данных стран долгота 0..360, а широта хранится с обратным знаком
  ;; (y-вниз карты), поэтому нормализуем перед проекцией.
  (let* ((lon (if (> lon 180) (- lon 360) lon))
         (lat (- lat))
         (la (* lat (/ 3.14159265 180.0)))
         (lo (* lon (/ 3.14159265 180.0)))
         (y2 (sin la))
         (x2 (* (cos la) (sin lo)))
         (z2 (* (cos la) (cos lo)))
         (cy (cos *globe-yaw*)) (sy (sin *globe-yaw*))
         (cp (cos *globe-pitch*)) (sp (sin *globe-pitch*))
         (x1 (- (* x2 cy) (* z2 sy)))
         (z1 (+ (* x2 sy) (* z2 cy)))
         (dy (+ (* y2 cp) (* z1 sp)))
         (dz (- (* z1 cp) (* y2 sp))))
    (if (> dz 0.0)
        (list (+ 100 (floor (* x1 *globe-r*)))
              (+ 118 (floor (* dy *globe-r*)))
              dz)
        #f)))

(define (draw-globe)
  (gpu-clear 0.01 0.012 0.03)
  ;; звёзды
  (let ((i 0))
    (while (< i 40)
      (let ((x (mod (hash-int i 23) 320)) (y (mod (hash-int i 47) 240)))
        (gpu-fill-rect x y 1 1 0.5 0.55 0.7))
      (set! i (+ i 1))))
  (globe-draw *map-tex* 100 118 *globe-r* *globe-yaw* *globe-pitch*)
  ;; страны: точки в их центрах
  (each-country
   (lambda (c)
     (let ((p (globe-project (table-get c "lon" 0.0) (table-get c "lat" 0.0))))
       (if p
           (begin
             (gpu-fill-rect (car p) (cadr p) 2 2 1.0 0.85 0.35)
             (if (= (table-get c "i" 0) *sel*)
                 (begin (gpu-fill-rect (- (car p) 1) (- (cadr p) 1) 4 4 0.4 1.0 0.5)
                        (draw-text (id-upper c) (+ (car p) 4) (cadr p) 1 (list 1.0 1.0 0.7)))))))))
  (for-each (lambda (u)
              (let ((p (globe-project (nth u 6) (nth u 7))))
                (if p
                    (begin (gpu-fill-rect (car p) (cadr p) 3 3 1.0 0.25 0.2)
                           (gpu-fill-rect (car p) (cadr p) 1 1 1.0 0.9 0.6)))))
            *ufos*)
  (for-each (lambda (st)
              (let ((p (globe-project (nth st 3) (nth st 4))))
                (if p (gpu-fill-rect (car p) (cadr p) 2 2 1.0 0.7 0.2))))
            *sites*)
  (draw-text "ГЛОБУС" 5 5 1 (list 0.6 0.9 1.0))
  (draw-text "A/D ВРАЩАТЬ  W/S НАКЛОН  V КАРТА" 5 226 1 (list 0.55 0.62 0.72)))

(define (globe-step!)
  (if (key-down? "a") (set! *globe-yaw* (- *globe-yaw* 0.04)))
  (if (key-down? "d") (set! *globe-yaw* (+ *globe-yaw* 0.04)))
  (if (key-down? "w") (set! *globe-pitch* (min 1.2 (+ *globe-pitch* 0.03))))
  (if (key-down? "s") (set! *globe-pitch* (max -1.2 (- *globe-pitch* 0.03))))
  (if (key-pressed? "v") (set! *globe-mode* (not *globe-mode*)))
  *globe-yaw*)

(define (draw-menu)
  (gpu-clear 0.01 0.014 0.03)
  ;; звёзды
  (let ((i 0))
    (while (< i 90)
      (let ((x (mod (hash-int i 17) 320))
            (y (mod (hash-int i 71) 240))
            (b (+ 0.22 (* 0.006 (mod (hash-int i 13) 90)))))
        (gpu-fill-rect x y 1 1 b b (+ 0.05 b)))
      (set! i (+ i 1))))
  ;; заголовок
  (ui-fill 0 0 320 34 *ui-dark*)
  (ui-fill 0 34 320 1 *ui-amber*)
  (draw-text "X-COM" 12 8 3 *ui-amber*)
  (draw-text "RLISP EDITION" 96 12 1 *ui-cyan*)
  (draw-text "ЖИВОЙ МИР, ДИПЛОМАТИЯ, ШПИОНАЖ" 12 24 1 *ui-dim*)
  ;; панель меню
  (ui-panel 24 48 272 96)
  (let ((j 0))
    (for-each (lambda (txt)
                (let ((y (+ 56 (* j 22))))
                  (ui-button 34 y 252 16 txt (= j *menu-sel*))
                  (set! j (+ j 1))))
              (menu-items)))
  ;; нижняя панель: графика и версия
  (ui-panel 24 152 272 46)
  (ui-kv 34 160 "ГРАФИКА:" (battle-art-name) *ui-green*)
  (ui-kv 34 172 "ДАННЫЕ:" "OPENXCOM .RUL" *ui-text*)
  (ui-kv 34 184 "МУЗЫКА:" (if *music-on* "ВКЛ" "ВЫКЛ") *ui-amber*)
  (ui-footer "МЫШЬ ИЛИ W/S, ПРОБЕЛ - ВЫБОР; ПЕРЕТАЩИТЕ PCK/TAB ДЛЯ ГРАФИКИ")
  (ui-fill 0 226 320 1 *ui-amber*))

(define (draw-cursor)
  ;; прицел в позиции мыши: в оригинале курсор был всегда виден
  (let ((x (mouse-x)) (y (mouse-y)))
    (if (and (>= x 0) (< x 320) (>= y 0) (< y 240))
        (begin
          (gpu-fill-rect (- x 3) y 7 1 1.0 0.85 0.3)
          (gpu-fill-rect x (- y 3) 1 7 1.0 0.85 0.3)
          (gpu-fill-rect (+ x 2) (+ y 2) 1 1 1.0 1.0 0.8)
          (gpu-fill-rect (- x 2) (- y 2) 1 1 1.0 1.0 0.8)))))

(define (draw-toast)
  (if (and (eq? *screen* 'geo) (not *globe-mode*) (< *frame* *toast-until*))
      (begin
        (gpu-fill-rect-a 4 132 312 12 0.0 0.0 0.0 0.65)
        (gpu-fill-rect 4 132 3 12 0.95 0.75 0.25)
        (draw-text (str-cut *toast* 36) 10 135 1 (list 1.0 0.95 0.7)))))

(define (draw-log)
  ;; одна последняя строка журнала — нижняя строка панели
  (if (not (null? *log*))
      (let* ((e (car *log*))
             (txt (string-append "Д" (number->string (car e)) " " (cadr e))))
        (draw-text (str-cut txt 76)
                   3 230 1 (list 0.95 0.90 0.70)))))


;; ─────────────────────────── экран исследований ───────────────────────────

(define (draw-progress-bar x y w frac)
  (gpu-fill-rect x y w 5 0.10 0.13 0.18)
  (let ((fill (floor (* w (fclamp frac 0.0 1.0)))))
    (gpu-fill-rect x y fill 5 0.25 0.75 0.55))
  (gpu-fill-rect x y w 1 0.30 0.55 0.70))

(define (draw-research)
  (gpu-clear 0.03 0.04 0.07)
  ;; заголовок
  (gpu-fill-rect 0 0 320 14 0.05 0.08 0.13)
  (gpu-fill-rect 0 14 320 1 0.20 0.55 0.75)
  (draw-text "X-COM RESEARCH" 4 4 1 (list 0.55 0.92 1.0))
  (draw-text (string-append "LABS " (number->string (table-get *xcom* "labs" 3))
                            "  RP " (number->string (floor (table-get *xcom* "rp" 0.0)))
                            "  DONE " (number->string (stat "research_done")))
             150 4 1 (list 0.75 0.85 0.70))
  ;; список
  (let* ((lst (research-list))
         (n (length lst))
         (rows 20)
         (sel (if (> n 0) (mod *rsel* n) 0)))
    (set! *rsel* sel)
    (set! *rscroll* (max 0 (- sel (min (- rows 1) sel))))
    (let ((i 0))
      (while (and (< i rows) (< (+ *rscroll* i) n))
        (let* ((name (nth lst (+ *rscroll* i)))
               (def (research-def name))
               (y (+ 18 (* i 8)))
               (active (= (+ *rscroll* i) sel)))
          (if active (gpu-fill-rect 2 y 316 7 0.10 0.18 0.28) #f)
          (gpu-fill-rect 3 (+ y 3) 2 2
                         (if active 1.0 0.35) (if active 0.85 0.45) (if active 0.35 0.40))
          (draw-text (research-row-name name) 9 y 1
                     (if active (list 1.0 0.95 0.55) (list 0.75 0.82 0.88)))
          (draw-text (number->string (nth def 1)) 176 y 1 (list 0.60 0.75 0.65))
          (draw-text (if (research-done? name) "DONE"
                         (if (research-deps-met? name) "OPEN" "LOCK"))
                     210 y 1
                     (cond ((research-done? name) (list 0.45 0.90 0.50))
                           ((research-deps-met? name) (list 0.85 0.85 0.45))
                           (else (list 0.55 0.45 0.45))))
          (draw-text (number->string (nth def 2)) 262 y 1 (list 0.50 0.60 0.70)))
        (set! i (+ i 1))))
    ;; детали выбранного
    (gpu-fill-rect 0 190 320 50 0.04 0.05 0.09)
    (gpu-fill-rect 0 190 320 1 0.20 0.55 0.75)
    (if (> n 0)
        (let* ((name (nth lst sel))
               (def (research-def name))
               (topic (table-get *xcom* "topic" "")))
          (draw-text (string-append "TOPIC " (research-row-name name)
                                    "  COST " (number->string (nth def 1))
                                    "  PTS " (number->string (nth def 2)))
                     4 194 1 (list 1.0 0.90 0.60))
          (draw-text (string-append "DEPS " (if (research-deps-met? name) "OK" "NOT MET")
                                    "  ITEM " (if (nth def 4) "YES" "NO")
                                    "  COST/DAY "
                                    (number->string (floor (* 1.5 (+ 0.0 (table-get *xcom* "labs" 3))))))
                     4 202 1 (list 0.70 0.80 0.75))
          (draw-text (if (string=? topic "") "TOPIC: NONE"
                         (string-append "IN WORK: " (research-row-name topic)))
                     4 210 1 (list 0.55 0.85 0.95))
          (draw-progress-bar 4 220 200
                             (if (string=? topic "") 0.0
                                 (/ (table-get *xcom* "rp" 0.0)
                                    (+ 1.0 (nth (research-def topic) 1))))))
        (draw-text "НЕТ ТЕМ ПО ФИЛЬТРУ" 4 200 1 (list 0.9 0.5 0.4)))
    (draw-text (string-append "A FILTER: " (if (eq? *rfilter* 'avail) "OPEN ONLY" "ALL")
                              "   W S SELECT   ENTER START   R MAP")
               4 228 1 (list 0.55 0.65 0.80))))


;; ─────────────────────────── экран агентств ───────────────────────────

(define (agencies-live-pool)
  (let ((p 0.0))
    (each-country (lambda (c) (set! p (+ p (/ (table-get c "funding" 0) 1000.0)))))
    p))

(define (agencies-live-total)
  (let ((t 0.0))
    (each-agency (lambda (a) (set! t (+ t (+ 5.0 (table-get a "score" 0))))))
    t))

(define (draw-agencies)
  (gpu-clear 0.03 0.04 0.07)
  (ui-header "СОВЕТ: ОРГАНИЗАЦИИ" "")
  (draw-text (string-append "ПУЛ " (number->string (floor (agencies-live-pool))) "K/МЕС")
             210 4 1 (list 0.75 0.85 0.70))
  (draw-text "АГЕНТСТВО   ОЧКИ  ДОЛЯ  КАЗНА  ПЕРЕХВАТЫ" 4 20 1 (list 0.70 0.75 0.60))
  (let ((i 0))
    (each-agency
     (lambda (a)
       (let ((y (+ 30 (* i 12))))
         (gpu-fill-rect 3 y 314 10 0.06 0.09 0.14)
         (draw-text (table-get a "name" "") 7 (+ y 3) 1 (list 1.0 0.92 0.55))
         (draw-text (number->string (table-get a "score" 0)) 90 (+ y 3) 1 (list 0.80 0.85 0.95))
         (draw-text (string-append
                     (number->string
                      (floor (* 100.0 (/ (+ 5.0 (table-get a "score" 0)) (agencies-live-total)))))
                     "P")
                    125 (+ y 3) 1 (list 0.60 0.90 0.70))
         (draw-text (number->string (floor (table-get a "treasury" 0.0))) 170 (+ y 3) 1 (list 0.85 0.80 0.60))
         (draw-text (number->string (table-get a "intercepts" 0)) 250 (+ y 3) 1 (list 0.90 0.60 0.55))
         (set! i (+ i 1)))))
  (draw-text "СОВЕТ ПЛАТИТ ПО ОЧКАМ: СБИВАЙ, ИССЛЕДУЙ, ОПЕРЕЖАЙ" 4 88 1 (list 0.70 0.78 0.72))
  (draw-text "ТВОИ ОЧКИ: ПЕРЕХВАТ I  ТРОФЕИ (ДЕМО)  ПАКТЫ G  РАЗВЕДКА S" 4 96 1 (list 0.55 0.65 0.80))
  (draw-text "R ИССЛЕДОВАНИЯ   O АГЕНТСТВА   SPACE ПАУЗА" 4 226 1 (list 0.55 0.65 0.80))
  (draw-progress-bar 4 110 200
                     (/ (+ 5.0 (table-get *xcom* "score" 0)) (agencies-live-total)))
  (draw-text "ДОЛЯ X-COM" 210 110 1 (list 0.60 0.75 0.65))))


;; ─────────────────────────── экран базы ───────────────────────────

(define (fac-color id)
  (cond ((string=? id "LABORATORY") (list 0.25 0.75 0.85))
        ((string=? id "WORKSHOP") (list 0.90 0.70 0.25))
        ((string=? id "LIVING_QUARTERS") (list 0.45 0.80 0.45))
        ((string=? id "ACCESS_LIFT") (list 0.35 0.55 0.95))
        ((> (fac-radar id) 0) (list 0.70 0.50 0.90))
        ((> (fac-defense id) 0) (list 0.90 0.40 0.40))
        (else (list 0.55 0.58 0.62))))

(define (fac-label id)
  (str-cut id 3))

(define (draw-base)
  (gpu-clear 0.03 0.04 0.07)
  (ui-header "БАЗА X-COM" "")
  (draw-text (string-append "КАЗНА " (number->string (floor (table-get *xcom* "treasury" 0.0))) "K"
                            "  СОДЕРЖ " (number->string (floor (base-upkeep-k))) "K/МЕС")
             150 4 1 (list 0.80 0.85 0.65))
  ;; сетка 6×6
  (let ((i 0))
    (while (< i 36)
      (let* ((x (mod i 6)) (y (floor (/ i 6)))
             (px (+ 8 (* x 20))) (py (+ 22 (* y 20)))
             (cell (base-cell i)))
        (if cell
            (let* ((id (nth cell 0)) (days (nth cell 1)) (col (fac-color id)))
              (gpu-fill-rect px py 19 19 (car col) (cadr col) (caddr col))
              (if (= (nth cell 2) 1)
                  (draw-text (fac-label id) (+ px 3) (+ py 7) 1 (list 0.05 0.06 0.08))
                  #f)
              (if (> days 0)
                  (begin
                    (gpu-fill-rect-a px py 19 19 0.0 0.0 0.0 0.45)
                    (if (= (nth cell 2) 1)
                        (draw-text (number->string days) (+ px 6) (+ py 9) 1 (list 1.0 0.85 0.4))))))
            (gpu-fill-rect px py 19 19 0.07 0.09 0.13))
        (if (= i *base-cursor*)
            (begin
              (gpu-fill-rect px py 19 1 1.0 1.0 1.0)
              (gpu-fill-rect px (+ py 18) 19 1 1.0 1.0 1.0)
              (gpu-fill-rect px py 1 19 1.0 1.0 1.0)
              (gpu-fill-rect (+ px 18) py 1 19 1.0 1.0 1.0))
            #f))
      (set! i (+ i 1))))
  ;; каталог построек
  (draw-text "ПОСТРОЙКИ (ЦЕНА K / ДНЕЙ)" 136 18 1 (list 0.70 0.78 0.62))
  (let ((j 0))
    (for-each
     (lambda (id)
       (let ((y (+ 26 (* j 8))))
         (if (= j *base-build-i*)
             (gpu-fill-rect 134 (- y 1) 184 8 0.10 0.18 0.28)
             #f)
         (draw-text (str-cut id 14) 138 y 1 (list 0.78 0.86 0.92))
         (draw-text (number->string (floor (/ (fac-cost id) 1000.0))) 240 y 1 (list 0.85 0.75 0.45))
         (draw-text (number->string (fac-days id)) 285 y 1 (list 0.60 0.78 0.80)))
       (set! j (+ j 1)))
     *fac-ids*))
  ;; кнопки
  (gpu-fill-rect 136 196 84 12 0.10 0.20 0.16)
  (gpu-fill-rect 136 196 84 1 0.30 0.75 0.45)
  (draw-text "СТРОИТЬ" 144 200 1 (list 0.75 0.95 0.80))
  (gpu-fill-rect 226 196 92 12 0.20 0.12 0.12)
  (gpu-fill-rect 226 196 92 1 0.80 0.35 0.30)
  (draw-text "СНЕСТИ" 240 200 1 (list 0.95 0.75 0.70))
  ;; итоги
  (draw-text (string-append "ЛАБ " (number->string (length (list (table-get *xcom* "labpts" 0))))
                            " ОЧКОВ " (number->string (table-get *xcom* "labpts" 0))
                            "  МАСТЕР " (number->string (table-get *xcom* "shoppts" 0))
                            "  РАДАР " (number->string (table-get *xcom* "radar" 0)))
             8 152 1 (list 0.70 0.82 0.78))
  (draw-text (string-append "ПОСТРОЕНО " (number->string (base-cells-built))
                            "  В СТРОЙКЕ " (number->string (base-building-count)))
             8 160 1 (list 0.70 0.82 0.78))
  (ui-footer "МЫШЬ ИЛИ КЛАВИШИ; ESC - НАЗАД"))


;; ─────────────────────────── экран боя ───────────────────────────

(define (b-screen-x gx gy) (+ *b-cam-x* (* (- gx gy) 12)))
(define (b-screen-y gx gy) (+ *b-cam-y* (* (+ gx gy) 6)))

(define (b-cam-center! gx gy)
  (set! *b-cam-x* (- 100 (* (- gx gy) 12)))
  (set! *b-cam-y* (- 118 (* (+ gx gy) 6))))

(define (b-screen->tile mx my)
  ;; обратная изометрия: экран → клетка (dx/12 + dy/6)/2, (dy/6 - dx/12)/2
  (let* ((dx (- mx *b-cam-x*))
         (dy (- my *b-cam-y*))
         (a (/ dx 12.0))
         (b (/ dy 6.0)))
    (list (floor (/ (+ a b) 2.0)) (floor (/ (- b a) 2.0)))))

(define (b-camera-follow!)
  ;; камера держит выбранного бойца в центре игровой области
  (let ((sel (nth *b-units* *b-sel*)))
    (if sel (b-cam-center! (table-get sel "x" 0) (table-get sel "y" 0)) #f)))

(define (b-palette)
  (let ((f (biome-color 0 0)) (w (biome-color 1 1))
        (c (biome-color 2 2)) (a (list 0.14 0.26 0.40)))
    (list (nth f 0) (nth f 1) (nth f 2)
          (nth w 0) (nth w 1) (nth w 2)
          (nth c 0) (nth c 1) (nth c 2)
          (nth a 0) (nth a 1) (nth a 2)
          0.62 0.64 0.68      ;; код 4: металл обшивки/стен базы
          0.34 0.36 0.42)))   ;; код 5: пол корабля/базы

(define (draw-b-smoke)
  (for-each (lambda (c)
              (let ((x (+ 8 (* (car c) 16)))
                    (y (+ 24 (* (cadr c) 16))))
                (gpu-fill-rect-a x y 16 16 0.70 0.72 0.75 0.30)))
            *b-smoke*))

(define (draw-battle)
  (gpu-clear 0.02 0.03 0.05)
  ;; фон из оригинального BACK01.BDY, если файлы игры на месте
  (if (and (> *b-bg* 0) (defined? '*b-bg*))
      (gpu-blit-tex *b-bg* 0 0 1.0 (list 0.55 0.55 0.55)))
  (gpu-fill-rect 0 0 320 14 0.06 0.05 0.05)
  (gpu-fill-rect 0 14 320 1 0.55 0.25 0.25)
  (draw-text "ТАКТИЧЕСКИЙ БОЙ" 4 4 1 (list 1.0 0.75 0.65))
  (draw-text (string-append (biome-name *b-biome*) " · "
                            (if (eq? *b-turn* 'xcom) "X-COM" "ПРИШЕЛЬЦЫ"))
             150 4 1 (list 0.95 0.85 0.55))
  ;; подложка под карту: ромбы не покрывают углы, фон не должен просвечивать
  (gpu-fill-rect 0 16 202 194 0.02 0.03 0.05)
  ;; карта: изометрические ромбы, отсечение и растеризация — в Rust
  (tilemap-draw *b-buf* *b-w* *b-h* *b-cam-x* *b-cam-y* (if (null? *b-pal*) (b-palette) *b-pal*))
  ;; пропсы биома: деревья/камни/машины
  (for-each (lambda (pr)
              (let ((px (b-screen-x (car pr) (cadr pr)))
                    (py (b-screen-y (car pr) (cadr pr)))
                    (kind (nth pr 2)))
                (cond ((= kind 0) (gpu-fill-rect (+ px 5) (+ py 3) 6 10 0.14 0.34 0.16))
                      ((= kind 1) (gpu-fill-rect (+ px 4) (+ py 6) 9 7 0.44 0.42 0.40))
                      ((= kind 2) (gpu-fill-rect (+ px 3) (+ py 5) 11 8 0.55 0.50 0.18))
                      (else (gpu-fill-rect (+ px 6) (+ py 4) 5 9 0.30 0.30 0.34)))))
            *b-props*)
  ;; дым поверх плиток, под юнитами
  (draw-b-smoke)
  ;; юниты спрайтами (CC0, 32x32 → 16x16)
  (let ((i 0))
    (for-each
     (lambda (u)
       (if (table-get u "alive" #f)
           (let ((px (- (b-screen-x (table-get u "x" 0) (table-get u "y" 0)) 8))
                 (py (- (b-screen-y (table-get u "x" 0) (table-get u "y" 0)) 14))
                 (tex (table-get *b-tex* (table-get u "frame" 0) #f))
                 (alien (eq? (table-get u "side" 'x) 'alien)))
             (if tex
                 (gpu-blit-tex tex px py 0.5
                               (if alien (list 1.0 0.75 0.70) (list 0.80 0.95 1.0)))
                 (gpu-fill-rect (+ px 4) (+ py 4) 8 8 0.6 0.8 1.0))
             (if (= i *b-sel*) 
                 (begin
                   (gpu-fill-rect px py 15 1 1.0 1.0 0.4)
                   (gpu-fill-rect px (+ py 14) 15 1 1.0 1.0 0.4)))
             ;; полоска здоровья
             (gpu-fill-rect px (+ py 13) 15 2 0.2 0.2 0.2)
             (gpu-fill-rect px (+ py 13)
                            (max 1 (floor (* 15 (/ (+ 0.0 (table-get u "hp" 0))
                                                   (+ 0.0 (table-get u "maxhp" 1))))))
                            2 (if alien 0.9 0.4) (if alien 0.35 0.9) 0.4)))
       (set! i (+ i 1)))
     *b-units*))
  ;; панель
  (gpu-fill-rect 200 24 118 192 0.05 0.06 0.09)
  (gpu-fill-rect 200 24 1 192 0.30 0.20 0.20)
  (let ((sel (nth *b-units* *b-sel*)))
    (if sel
        (begin
          (draw-text (string-append "ЮНИТ: " (table-get sel "name" "")) 204 28 1 (list 0.9 0.9 0.6))
          (draw-text (string-append "HP " (number->string (table-get sel "hp" 0))
                                    "/" (number->string (table-get sel "maxhp" 1)))
                     204 38 1 (list 0.8 0.85 0.8))
          (draw-text (string-append "TU " (number->string (table-get sel "tu" 0))
                                    "/" (number->string (table-get sel "maxtu" 1)))
                     204 46 1 (list 0.8 0.85 0.8))
          (draw-text (string-append "X " (number->string (table-get sel "x" 0))
                                    " Y " (number->string (table-get sel "y" 0)))
                     204 54 1 (list 0.7 0.75 0.8))))
  (let ((sel (nth *b-units* *b-sel*)))
    (if sel
        (begin
          (draw-text (weapon-short (table-get sel "weapon" "STR_RIFLE")) 204 68 1 (list 0.70 0.80 0.88))
          (draw-text (string-append "УРОН " (number->string (table-get sel "dmg" 26)))
                     204 76 1 (list 0.75 0.80 0.75))
          (draw-text (string-append "ТОЧН " (number->string (floor (table-get sel "acc" 55))))
                     204 84 1 (list 0.75 0.80 0.75))
          (draw-text (string-append "TU " (number->string (table-get sel "tu-cost" 25))
                                    "  ПАТР " (number->string (table-get sel "ammo" 0)))
                     204 92 1 (list 0.75 0.80 0.75))
          (draw-text (string-append "ГРАНАТ " (number->string (table-get sel "grenades" 0)))
                     204 100 1 (list 0.85 0.75 0.55)))))
  (draw-text (string-append "СВОИ " (number->string (b-side-alive 'xcom))
                            " / ЧУЖИЕ " (number->string (b-side-alive 'alien)))
             204 118 1 (list 0.75 0.85 0.75))
  (draw-text (string-append "ДЫМ " (number->string (length *b-smoke*)))
             204 126 1 (list 0.70 0.75 0.80))
  ;; кнопка конца хода
  (gpu-fill-rect 204 190 110 14 0.20 0.12 0.12)
  (gpu-fill-rect 204 190 110 1 0.85 0.35 0.30)
  (draw-text "ПРОБЕЛ: КОНЕЦ ХОДА" 208 194 1 (list 1.0 0.8 0.7))
  ;; лог
  (gpu-fill-rect 0 220 320 20 0.04 0.05 0.08)
  (draw-text (str-cut *b-log* 76) 4 224 1 (list 1.0 0.9 0.65))
  (draw-text "МЫШЬ: БОЕЦ / КЛЕТКА / ВРАГ   T КАРТА" 4 232 1 (list 0.55 0.62 0.75))
  (if *b-over*
      (begin
        (gpu-fill-rect-a 60 96 200 40 0.0 0.0 0.0 0.75)
        (draw-text (if (eq? *b-over* 'win) "ПОБЕДА" "ПОРАЖЕНИЕ") 120 108 2
                   (if (eq? *b-over* 'win) (list 0.4 1.0 0.5) (list 1.0 0.35 0.3)))))))


;; ─────────────────────────── производство ───────────────────────────

(define (draw-stores)
  (gpu-clear 0.03 0.04 0.07)
  (ui-header "СКЛАД И ПЛЕННЫЕ" "")
  (draw-text (string-append "КАЗНА " (number->string (floor (table-get *xcom* "treasury" 0.0))) "K")
             210 4 1 (list 0.85 0.85 0.70))
  ;; пленные + допрос
  (draw-text (string-append "ПЛЕННЫХ: " (number->string (table-get *xcom* "prisoners" 0)))
             4 20 1 (list 0.95 0.80 0.55))
  (gpu-fill-rect 4 30 110 13 0.12 0.22 0.16)
  (draw-text "ДОПРОС (I)" 12 33 1 (list 0.85 0.90 0.75))
  ;; трофеи и склад
  (draw-text "ИЗДЕЛИЯ" 4 50 1 (list 0.70 0.85 0.75))
  (let ((j 0))
    (for-each (lambda (id)
                (if (and (< j 14) (> (stores-of id) 0))
                    (begin
                      (draw-text (cut-str id 18) 8 (+ 60 (* j 8)) 1 (list 0.85 0.90 0.92))
                      (draw-text (string-append "x" (number->string (stores-of id)))
                                 150 (+ 60 (* j 8)) 1 (list 0.75 0.85 0.70)))
                      (set! j (+ j 1))))
              *mids*))
  ;; правая колонка: крафты, бойцы, трофеи
  (gpu-fill-rect 200 18 116 190 0.05 0.06 0.08)
  (draw-text (string-append "ТРОФЕИ " (number->string (table-get *xcom* "salvage" 0))) 204 22 1 (list 0.90 0.85 0.55))
  (draw-text (craft-status-line) 204 32 1 (list 0.55 0.88 0.95))
  (draw-text (string-append "БОЙЦОВ " (number->string (length *roster*))
                            " РАН " (number->string (roster-wounded-count)))
             204 42 1 (list 0.85 0.85 0.75))
  (draw-text (string-append "ПРИШЕЛЬЦЕВ В МИРЕ " (number->string (length *ufos*)))
             204 52 1 (list 0.95 0.70 0.60))
  (draw-text (string-append "ОБЪЕКТОВ " (number->string (length *sites*)))
             204 62 1 (list 0.95 0.85 0.55))
  (draw-text "МЫШЬ/I ДОПРОС   I КАРТА" 4 226 1 (list 0.55 0.62 0.75)))

(define (draw-manuf)
  (gpu-clear 0.03 0.04 0.07)
  (ui-header "ПРОИЗВОДСТВО" "")
  (draw-text (string-append "КАЗНА " (number->string (floor (table-get *xcom* "treasury" 0.0))) "K"
                            "  ОЧЕРЕДЬ " (number->string (length *m-queue*)))
             170 4 1 (list 0.75 0.85 0.70))
  (draw-text "ИЗДЕЛИЕ        ЦЕНА ДН  СТАТУС" 4 18 1 (list 0.70 0.75 0.60))
  (let ((j 0))
    (for-each
     (lambda (id)
       (if (< j 18)
           (let ((y (+ 26 (* j 8))))
             (if (= j *m-sel*) (gpu-fill-rect 2 (- y 1) 200 8 0.10 0.18 0.28))
             (draw-text (cut-str id 13) 5 y 1 (list 0.82 0.88 0.92))
             (draw-text (number->string (floor (/ (manuf-cost id) 1000.0))) 110 y 1 (list 0.85 0.75 0.45))
             (draw-text (number->string (manuf-days id)) 145 y 1 (list 0.60 0.78 0.80))
             (draw-text (if (manuf-unlocked? id) "ОТКР" "ЗАКР") 165 y 1
                        (if (manuf-unlocked? id) (list 0.45 0.85 0.50) (list 0.60 0.50 0.50))))
           #f)
       (set! j (+ j 1)))
     *mids*))
  ;; очередь и склад
  (gpu-fill-rect 208 24 108 150 0.05 0.06 0.09)
  (draw-text "ОЧЕРЕДЬ" 212 28 1 (list 0.70 0.82 0.70))
  (let ((k 0))
    (for-each (lambda (job)
                (if (< k 6)
                    (draw-text (string-append (cut-str (nth job 0) 12) " "
                                              (number->string (nth job 1)) "Д x"
                                              (number->string (nth job 2)))
                               212 (+ 38 (* k 8)) 1 (list 0.85 0.85 0.70)))
                (set! k (+ k 1)))
              *m-queue*))
  (draw-text "СКЛАД" 212 96 1 (list 0.70 0.82 0.70))
  (let ((n 0) (y 106))
    (for-each (lambda (id)
                (if (and (> (stores-of id) 0) (< n 5))
                    (begin
                      (draw-text (string-append (cut-str id 11) " x" (number->string (stores-of id)))
                                 212 y 1 (list 0.80 0.90 0.75))
                      (set! y (+ y 8))
                      (set! n (+ n 1)))))
              *mids*))
  (gpu-fill-rect 208 184 108 14 0.10 0.20 0.16)
  (gpu-fill-rect 208 184 108 1 0.30 0.75 0.45)
  (draw-text "СТРОИТЬ 1" 220 188 1 (list 0.75 0.95 0.80))
  (ui-footer "МЫШЬ ИЛИ КЛАВИШИ; ESC - НАЗАД"))

;; ─────────────────────────── UFOpaedia ───────────────────────────

(define *p-sel* 0)

(define (wrap-lines text width max-lines)
  ;; режем по словам без string-split: идём по символам
  (let ((out '()) (line "") (i 0) (n (string-length text)) (words 0))
    (while (and (< i n) (< (length out) max-lines))
      (let ((ch (string-at text i)))
        (if (string=? ch " ")
            (begin
              (if (<= (string-length line) width)
                  (set! line (string-append line " "))
                  (begin (set! out (cons line out)) (set! line ""))))
            (begin
              (set! line (string-append line ch))
              (if (> (string-length line) width)
                  (begin (set! out (cons line out)) (set! line "")))))
        (set! i (+ i 1))))
    (if (and (> (string-length line) 0) (< (length out) max-lines))
        (set! out (cons line out)))
    (reverse out)))

(define (draw-paedia)
  (gpu-clear 0.03 0.04 0.07)
  (ui-header "UFOPAEDIA" "")
  (let ((arts (upedia-known)))
    (draw-text (string-append "СТАТЕЙ " (number->string (length arts)))
               240 4 1 (list 0.75 0.75 0.85))
    (let ((j 0))
      (for-each (lambda (e)
                  (if (< j 9)
                      (let ((y (+ 20 (* j 9))))
                        (if (= j (mod *p-sel* (max 1 (length arts))))
                            (gpu-fill-rect 2 (- y 1) 150 9 0.12 0.12 0.24))
                        (draw-text (cut-str (nth e 1) 18) 5 y 1 (list 0.85 0.85 0.95))))
                  (set! j (+ j 1)))
                arts))
    (gpu-fill-rect 160 18 158 200 0.05 0.06 0.09)
    (if (> (length arts) 0)
        (let* ((e (nth arts (mod *p-sel* (length arts))))
               (lines (wrap-lines (nth e 2) 36 16))
               (k 0))
          (draw-text (cut-str (nth e 1) 36) 164 22 1 (list 1.0 0.90 0.60))
          (for-each (lambda (l)
                      (draw-text l 164 (+ 34 (* k 8)) 1 (list 0.80 0.85 0.85))
                      (set! k (+ k 1)))
                    lines))
        (draw-text "ПОКА НИЧЕГО НЕ ИЗУЧЕНО" 164 22 1 (list 0.85 0.60 0.50)))
    (ui-footer "МЫШЬ ИЛИ КЛАВИШИ; ESC - НАЗАД")))


;; ─────────────────────────── личный состав ───────────────────────────

(define (craft-status-line)
  ;; состояние перехватчиков игрока
  (let ((ready 0) (repair 0) (busy 0) (gone 0))
    (for-each (lambda (pair)
                (let ((c (cadr pair)))
                  (if c
                      (let ((st (table-get c "state" "ready")))
                        (cond ((string=? st "ready") (set! ready (+ ready 1)))
                              ((string=? st "repair") (set! repair (+ repair 1)))
                              ((string=? st "engaged") (set! busy (+ busy 1)))
                              ((string=? st "destroyed") (set! gone (+ gone 1)))
                              (else #f))))))
              (craft-index->table))
    (string-append "КР " (number->string ready) " ГОТ"
                   (if (> busy 0) (string-append " " (number->string busy) "БОЙ") "")
                   (if (> repair 0) (string-append " " (number->string repair) "РЕМ") ""))))

(define (weapon-short id)
  (if (and (>= (string-length id) 4) (string=? (cut-str id 4) "STR_"))
      (cut-str-off id 4)
      id))

(define (draw-roster)
  (gpu-clear 0.03 0.04 0.07)
  (ui-header "ЛИЧНЫЙ СОСТАВ" "")
  (draw-text (string-append "СОЛДАТ " (number->string (length *roster*))
                            "  ЖАЛОВАНЬЕ " (number->string (floor (roster-salary!))) "K/МЕС")
             160 4 1 (list 0.80 0.85 0.70))
  (draw-text "ИМЯ      ЗВАНИЕ     TU HP СТР МИС УБ ОРУЖИЕ" 4 18 1 (list 0.70 0.72 0.60))
  (let ((j 0))
    (each-soldier
     (lambda (s)
       (if (< j 12)
           (let ((y (+ 26 (* j 10))))
             (if (= j *r-sel*) (gpu-fill-rect 2 (- y 1) 314 10 0.16 0.13 0.08))
             (draw-text (cut-str (table-get s "name" "") 9) 6 y 1 (list 0.90 0.90 0.95))
             (draw-text (cut-str (table-get s "rank" "") 10) 50 y 1 (list 0.85 0.80 0.55))
             (draw-text (number->string (table-get s "tu" 0)) 140 y 1 (list 0.75 0.85 0.85))
             (draw-text (number->string (table-get s "health" 0)) 160 y 1 (list 0.75 0.85 0.85))
             (draw-text (number->string (table-get s "firing" 0)) 182 y 1 (list 0.90 0.80 0.55))
             (draw-text (number->string (table-get s "missions" 0)) 212 y 1 (list 0.75 0.80 0.90))
             (draw-text (number->string (table-get s "kills" 0)) 240 y 1 (list 0.90 0.60 0.55))
             (draw-text (cut-str (weapon-short (table-get s "weapon" "STR_RIFLE")) 10)
                        256 y 1 (list 0.80 0.85 0.95))
             (if (> (table-get s "wounded" 0) 0)
                 (draw-text (string-append "РАН " (number->string (table-get s "wounded" 0)))
                            296 y 1 (list 1.0 0.55 0.45)))))
       (set! j (+ j 1)))))
  (gpu-fill-rect 8 186 130 14 0.10 0.18 0.14)
  (gpu-fill-rect 8 186 130 1 0.30 0.75 0.45)
  (draw-text "НАНЯТЬ 40K" 20 190 1 (list 0.75 0.95 0.80))
  (draw-text "НАЙМ: КНОПКА ИЛИ H   P КАРТА" 8 210 1 (list 0.55 0.62 0.75))
  (draw-text "ОПЫТ: МИССИИ→ЗВАНИЕ, УБИЙСТВА→СТРЕЛЬБА" 8 212 1 (list 0.60 0.66 0.72))
  (draw-text (string-append "РАНЕНЫХ " (number->string (roster-wounded-count))
                            " | БРОНЯ: СТРОКА ВЫШЕ")
             8 220 1 (list 0.85 0.70 0.55))
  (draw-text (string-append "КАЗНА " (number->string (floor (table-get *xcom* "treasury" 0.0))) "K")
             8 230 1 (list 0.85 0.80 0.60)))

(define (draw)
  (cond
   ((eq? *screen* 'menu) (draw-menu))
   ((eq? *screen* 'stores) (draw-stores))
   ((eq? *screen* 'roster) (draw-roster))
   ((eq? *screen* 'manuf) (draw-manuf))
   ((eq? *screen* 'paedia) (draw-paedia))
   ((eq? *screen* 'battle) (draw-battle))
   ((eq? *screen* 'base) (draw-base))
   ((eq? *screen* 'agencies) (draw-agencies))
   ((eq? *screen* 'research) (draw-research))
   ((and (eq? *screen* 'geo) *globe-mode*) (draw-globe))
   (else
    (gpu-clear 0.02 0.03 0.06)
    (draw-map)
    (draw-countries)
    (draw-ufos)
    (draw-sites)
    (draw-base-marker)
    (draw-panel)
    (draw-log)))
  (if (and (eq? *screen* 'geo) *base-alarm*)
      (begin
        (gpu-fill-rect-a 60 20 200 12 0.35 0.05 0.05 0.75)
        (draw-text "ТРЕВОГА: ИДУТ НА БАЗУ — Y ОБОРОНА" 66 23 1 (list 1.0 0.75 0.60))))
  (draw-cursor)
  (draw-toast)
  (gpu-present))

