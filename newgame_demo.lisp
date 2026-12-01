;; newgame_demo.lisp — карта сразу после «НОВОЙ ИГРЫ»
(load "geoscape.lisp")
(set! *difficulty* 3)
(menu-activate! 0)
(dotimes (i 25) (w-tick!))
(define (update dt) #f)
