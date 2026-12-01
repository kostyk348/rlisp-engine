;; battle_demo.lisp — статичный кадр тактического боя для проверки графики
;; rlisp-engine --script battle_demo.lisp --capture gen/battle --frames 3 --fast
(load "geoscape.lisp")

(battle-load-art!)
(battle-new 11)
(set! *screen* 'battle)
;; пара ходов обеих сторон, чтобы в логе был бой
;; один обмен выстрелами, чтобы в логе был результат, но бой не закончился
(set! *b-sel* 0)
(b-shoot! (nth *b-units* 0) (nth *b-units* 4))
(battle-end-turn!)
(set! *b-sel* 1)

(define (update dt) #f)
