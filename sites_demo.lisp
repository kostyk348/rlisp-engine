;; sites_demo.lisp — карта с объектами и подсказкой
(load "geoscape.lisp")
(dotimes (i 40) (w-tick!))
(set! *screen* 'geo)
(if (> (length *sites*) 0)
    (begin
      (set! *site-sel* 0)
      (set-toast! (string-append (site-title (nth (car *sites*) 0)) " - G ВЫЛЕТ"))))
(define (update dt) #f)
