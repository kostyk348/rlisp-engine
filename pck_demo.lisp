;; pck_demo.lisp — бой на графике из PCK/TAB + фон BDY
(load "geoscape.lisp")
(battle-load-art!)
(battle-new 7)
(set! *screen* 'battle)
(define (update dt) #f)
