;; ui_demo.lisp — экран исследований в новом оформлении
(load "geoscape.lisp")
(menu-activate! 0)
(dotimes (i 10) (w-tick!))
(set! *screen* 'research)
(define (update dt) #f)
