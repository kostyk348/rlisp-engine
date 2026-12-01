;; ufo_map_demo.lisp — бой у тарелки в лесу
(load "geoscape.lisp")
(battle-load-art!)
(set! *b-biome-hint* "FOREST")
(set! *b-ufo-hint* "battleship")
(battle-new 41)
(set! *screen* 'battle)
(b-cam-center! 25 25)
(define (update dt) #f)
