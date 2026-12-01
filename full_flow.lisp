;; full_flow.lisp — сквозной прогон: меню → новая игра → перехват →
;; крушение → вылет → бой → трофеи → сохранение → загрузка
(load "geoscape.lisp")
(menu-activate! 0)                       ;; новая игра (сложность по умолчанию 3)
(display (string-append "1. игра: " (symbol->string *screen*)
                        " | стран " (number->string (length *countries*)) "\n"))
(dotimes (i 30) (w-tick!))
(display (string-append "2. мир: день " (number->string *day*)
                        " | НЛО " (number->string (length *ufos*))
                        " | объектов " (number->string (length *sites*)) "\n"))
;; перехват первого НЛО своим крафтом
(if (> (length *ufos*) 0)
    (begin
      (set! *ufo-sel* 0)
      (display (string-append "3. перехват: " (intercept-start! (nth *ufos* 0)) "\n"))
      (dotimes (i 40) (dogfight-step!))
      (display (string-append "   после боя: перехватов " (number->string (length *intercepts*))
                              " | НЛО " (number->string (length *ufos*)) "\n"))))
;; вылет на объект
(if (> (length *sites*) 0)
    (begin
      (set! *site-sel* 0)
      (define st (site-selected))
      (launch-site! st)
      (display (string-append "4. вылет: карта " (biome-name *b-biome*)
                              " | тарелка «" *b-ufo-hint* "» | юнитов "
                              (number->string (length *b-units*)) "\n"))
      (define r (b-auto-battle! 120))
      (display (string-append "5. бой: " (if (eq? r 'win) "ПОБЕДА" (if (eq? r 'lose) "ПОРАЖЕНИЕ" "НИЧЬЯ")) "\n"))
      (site-resolve! st (eq? r 'win))
      (set! *screen* 'geo)))
(display (string-append "6. итог: очки " (number->string (table-get *xcom* "score" 0))
                        " | трофеи " (number->string (table-get *xcom* "salvage" 0))
                        " | пленные " (number->string (table-get *xcom* "prisoners" 0)) "\n"))
(display (string-append "7. сохранение: " (w-save "saves/flow.json") "\n"))
(set! *started* #f)
(display (string-append "8. загрузка: " (w-load "saves/flow.json")
                        " | день " (number->string *day*) "\n"))
(define (update dt) #f)
