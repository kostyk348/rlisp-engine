;; manuf_demo.lisp — кадр экрана производства с открытыми темами и очередью
(load "geoscape.lisp")

;; открываем темы, чтобы часть изделий стала доступна (как после исследований)
(for-each (lambda (t) (table-set! (table-get *xcom* "done") t 1))
          (list "LASER_CANNON" "FUSION_MISSILE" "PLASMA_CANNON" "LASER_PISTOL"))

(set! *screen* 'manuf)
(set! *m-sel* 1)
;; пускаем одно изделие в производство, чтобы очередь была видна
(manuf-start! (nth *mids* *m-sel*) 1)
(manuf-start! (nth *mids* 3) 2)

(define (update dt) #f)
