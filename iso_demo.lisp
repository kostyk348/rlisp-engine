;; iso_demo.lisp — изометрия, город 50×50, камера в центре карты
(load "geoscape.lisp")
(battle-load-art!)
(set! *b-biome-hint* "URBAN")
(battle-new 31)
(set! *screen* 'battle)
(b-cam-center! 25 25)
(define (update dt) #f)
