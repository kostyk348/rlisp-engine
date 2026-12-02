;; input.lisp — Уровень 3: Input DSL (по ТЗ §5.6).
;; Обёртка над сырыми событиями input-poll: хранит состояние между кадрами.

(define *keys* (make-table))         ; клавиша → #t (держится) / #f (отпущена)
;; ——— мышь (приходит из WASM-фасада; в нативном режиме событий нет) ———
(define *mx* 0.0)
(define *my* 0.0)
(define *mdown* #f)
(define *mclick* #f)                 ; клик в этом кадре
(define *mbtn* 0)
(define *dbg-clicks* 0)   ;; счётчик mouse-down (диагностика ввода)
(define *keys-pressed* (make-table)) ; клавиша → #t в кадре нажатия

(define (process-events events)
  (for-each
   (lambda (ev)
     (let ((kind (car ev)) (key (cadr ev)))
       (cond ((eq? kind 'key-down)
              (begin (table-set! *keys* key #t)
                     (table-set! *keys-pressed* key #t)))
             ((eq? kind 'key-up)
              (table-set! *keys* key #f))
             ((eq? kind 'mouse-move)
              (set! *mx* (cadr ev))
              (set! *my* (caddr ev)))
             ((eq? kind 'mouse-down)
              (begin (set! *dbg-clicks* (+ *dbg-clicks* 1))
                     (set! *mx* (cadr ev))
                     (set! *my* (caddr ev))
                     (set! *mdown* #t)
                     (set! *mclick* #t)
                     (set! *mbtn* (nth ev 3))))
             ((eq? kind 'mouse-up)
              (begin (set! *mx* (cadr ev))
                     (set! *my* (caddr ev))
                     (set! *mdown* #f)))
             (else #f))))
   events))

(define (poll-input)
  (process-events (input-poll)))

;; удержание — чистое состояние: #t от key-down до key-up. Окна по времени
;; (0.2с реального, потом 0.5с и 36 sim-кадров) обрывали удержание раньше
;; key-up: в headless-прогоне sim_time идёт медленнее стенного, ходьба
;; замирала. Авто-release для терминального режима делает runner.rs.
(define (key-down? k)
  (table-get *keys* k #f))

(define (key-pressed? k)
  (table-get *keys-pressed* k #f))

;; вызывается ядром после draw() каждый кадр
(define (frame-end)
  (table-clear! *keys-pressed*))

;; клик-защёлка: mouse-down ставит флаг, игра снимает его сама (consume-click!).
;; Раньше frame-end гасил флаг в конце кадра, и клик, пришедший между
;; опросом и концом кадра, терялся — кнопки в браузере «не нажимались».
(define (consume-click!)
  (if *mclick* (begin (set! *mclick* #f) #t) #f))

;; ——— доступ к мыши из сцен ———
(define (mouse-x) *mx*)
(define (mouse-y) *my*)
(define (mouse-down?) *mdown*)
(define (mouse-clicked?) *mclick*)
