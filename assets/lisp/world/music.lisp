;; music.lisp — процедурная музыка (без внешних файлов)
;;
;; HAL умеет sound-synth (square/saw/triangle/sine/noise + ADSR) и sound-play.
;; Музыка — простой секвенсор: тема (массив частот), шаг, длительность ноты.
;; Три темы: меню (спокойная), геоскейп (напряжённая), бой (жёсткая).
;; Всё детерминировано: порядок нот фиксирован, случайность только в акцентах
;; через random-int (идёт от seed мира, поэтому replay не страдает —
;; звук не входит в хеш кадра).

(define *music-track* "none")
(define *music-step* 0)
(define *music-wait* 0)
(define *music-on* #t)

;; частоты (Гц) — минорная пентатоника, чтобы не звучало фальшиво
(define *m-root* 220.0)
;; полутон выше/ниже: таблица 12 ratios + октавы (без exp/ln)
(define *m-ratios* (list 1.0 1.0595 1.1225 1.1892 1.2599 1.3348
                         1.4142 1.4983 1.5874 1.6818 1.7818 1.8877))

(define (semi n)
  (let* ((oct (floor (/ n 12)))
         (st (- n (* oct 12)))
         (ratio (nth *m-ratios* (mod st 12)))
         (octave (cond ((>= oct 1) 2.0) ((<= oct -1) 0.5) (else 1.0))))
    (* *m-root* ratio octave)))

(define (music-theme name)
  (cond ((string=? name "menu") (list 0 3 7 10 7 3 5 12))
        ((string=? name "geo") (list 0 0 3 5 7 5 3 0 10 7))
        ((string=? name "battle") (list 0 1 5 6 5 1 0 12 6 5))
        (else (list 0))))

(define (music-cover name)
  ;; бас: на кварту ниже, длиннее
  (cond ((string=? name "menu") 0)
        ((string=? name "geo") -12)
        ((string=? name "battle") -12)
        (else 0)))

(define (music-start! name)
  (if (not (string=? *music-track* name))
      (begin
        (set! *music-track* name)
        (set! *music-step* 0)
        (set! *music-wait* 0)
        (sound-stop-all)
        ;; бас-подложка на 8 секунд
        (if *music-on*
            (sound-play (sound-synth "triangle" (semi (music-cover name)) 8.0
                                     0.4 0.2 0.7 1.2)))
        (log! (string-append "МУЗЫКА: " name)))))

(define (music-stop!)
  (set! *music-track* "none")
  (sound-stop-all))

(define (music-step!)
  ;; вызывается каждый кадр: играем следующую ноту по таймеру
  (if (and *music-on* (not (string=? *music-track* "none")))
      (begin
        (set! *music-wait* (- *music-wait* 1))
        (if (<= *music-wait* 0)
            (let* ((theme (music-theme *music-track*))
                   (n (nth theme (mod *music-step* (length theme))))
                   (dur (if (string=? *music-track* "battle") 0.16 0.34))
                   (wave (if (string=? *music-track* "battle") "square" "sine")))
              (sound-play (sound-synth wave (semi n) dur 0.01 0.08 0.45 0.2))
              (set! *music-step* (+ *music-step* 1))
              (set! *music-wait* (if (string=? *music-track* "battle") 12 26)))))))

(define (music-toggle!)
  (set! *music-on* (not *music-on*))
  (if (not *music-on*) (sound-stop-all) #f)
  (if *music-on* "МУЗЫКА ВКЛ" "МУЗЫКА ВЫКЛ"))
