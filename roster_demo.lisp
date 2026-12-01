;; roster_demo.lisp — кадр экрана личного состава
(load "geoscape.lisp")
(set! *screen* 'roster)
(roster-hire!)
;; имитируем опыт: два боя у первых бойцов
(roster-after-battle! 2 4)
(roster-after-battle! 1 3)
(define (update dt) #f)
