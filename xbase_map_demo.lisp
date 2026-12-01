;; xbase_map_demo.lisp — оборона базы X-COM
(load "geoscape.lisp")
(battle-load-art!)
(set! *b-biome-hint* "XBASE")
(set! *b-ufo-hint* "")
(battle-new 43)
(set! *screen* 'battle)
(b-cam-center! 12 8)
(define (update dt) #f)
