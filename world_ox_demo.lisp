;; world_ox_demo.lisp — 360 дней живого мира OpenXcom на rlisp-engine
;; Запуск: rlisp-engine --script world_ox_demo.lisp --fast --frames 360
;; Детерминизм: одинаковый seed → одинаковый world-hash (сверить двумя прогонами).

(load "assets/lisp/world/world_ox.lisp")

(define *seed* 20261201)
(define *done* #f)

(ox-world-new *seed*)
(display (string-append "WORLD-OX seed=" (number->string *seed*)
                        " стран=" (number->string (length *countries*))
                        " регионов=" (number->string (length *regions*))
                        " миссий=" (number->string (length *ox-missions*))
                        " типов НЛО=" (number->string (length *ox-ufos*)) "\n"))

(define (player-schedule d)
  (cond
   ((= d 30) (display (string-append "  [X-COM] разведка США: " (xcom! 'spy "usa") "\n")))
   ((= d 60) (display (string-append "  [X-COM] пакт Европа: " (xcom! 'trade-deal "germany" "france") "\n")))
   ((= d 90) (display (string-append "  [X-COM] подъём ПВО Индии: " (xcom! 'scramble "india") "\n")))
   ((= d 120) (display (string-append "  [X-COM] фракция в Нигерии: " (xcom! 'fund-faction "nigeria" 50.0) "\n")))
   ((= d 150) (display (string-append "  [X-COM] трофеи: " (xcom! 'salvage 4) "\n")))
   ((= d 180) (display (string-append "  [X-COM] разведка Китая: " (xcom! 'spy "china") "\n")))
   ((= d 240) (display (string-append "  [X-COM] пакт США-Япония: " (xcom! 'trade-deal "usa" "japan") "\n")))
   ((= d 300) (display (string-append "  [X-COM] трофеи: " (xcom! 'salvage 5) "\n")))
   (else #f)))

(define (update dt)
  (w-tick!)
  (player-schedule *day*)
  (if (= (mod *day* 30) 0) (world-report))
  (if (and (= *day* 360) (not *done*))
      (begin
        (set! *done* #t)
        (display (string-append "\nХЕШ МИРА: " (number->string (world-hash)) "\n"))
        (display (string-append "ПРОВАЛОВ ИНВАРИАНТОВ: " (number->string (world-check)) "\n")))))

(define (draw) #f)
