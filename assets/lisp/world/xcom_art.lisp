;; xcom_art.lisp — ГРАФИКА ИЗ ОРИГИНАЛЬНОЙ ИГРЫ
;;
;; Порядок поиска:
;;   1) папка оригинальной игры (data/xcom1 или assets/xcom_orig): UNITS.PCK/TAB
;;      + PALETTES.DAT — настоящие спрайты X-COM (файлы игрока, не в репозитории);
;;   2) синтетический набор assets/xcom_orig_sample (проверка пайплайна PCK/TAB);
;;   3) CC0-спрайты assets/battle (работает без файлов игры).
;;
;; Формат читает Rust-HAL (src/hal/xcom_assets.rs): RLE и заголовки PCK,
;; смещения из TAB, фон BDY 320×200. Lisp только выбирает источник.

(define *art-source* "cc0")     ;; "xcom" | "sample" | "cc0"
(define *b-bg* 0)               ;; текстура фона BDY (0 = нет)

(define (art-find-units)
  ;; 0) файлы, закинутые пользователем (браузер/приложение) — виртуальные ассеты;
  ;; 1) папка оригинальной игры; 2) assets/xcom_orig; 3) пробный набор
  (if (and (asset-has? "UNITS.PCK") (asset-has? "UNITS.TAB"))
      (list "UNITS.PCK" "UNITS.TAB"
            (if (asset-has? "PALETTES.DAT") "PALETTES.DAT" ""))
      (art-find-units-file)))

(define (art-find-units-file)
  (let ((cands (list
                (list "data/xcom1/UNITS.PCK" "data/xcom1/UNITS.TAB" "data/xcom1/PALETTES.DAT")
                (list "assets/xcom_orig/UNITS.PCK" "assets/xcom_orig/UNITS.TAB"
                      "assets/xcom_orig/PALETTES.DAT")
                (list "assets/xcom_orig_sample/UNITS.PCK" "assets/xcom_orig_sample/UNITS.TAB"
                      "assets/xcom_orig_sample/PALETTES.DAT")))
        (found #f))
    (for-each (lambda (c)
                (if (not found)
                    (if (file-exists? (nth c 1)) (set! found c))))
              cands)
    found))

(define (art-find-bg)
  (if (asset-has? "BACK01.BDY")
      "BACK01.BDY"
      (art-find-bg-file)))

(define (art-find-bg-file)
  (let ((out ""))
    (for-each (lambda (p) (if (and (string=? out "") (file-exists? p)) (set! out p)))
              (list "data/xcom1/BACK01.BDY" "assets/xcom_orig/BACK01.BDY"
                    "assets/xcom_orig_sample/BACK01.BDY"))
    out))

(define (battle-load-art!)
  ;; 14 кадров бойцов: из PCK, если файлы есть, иначе CC0 PNG
  (set! *b-tex* (make-table))
  (let ((src (art-find-units)))
    (if src
        (begin
          (let ((ids (pck-frames (nth src 0) (nth src 1) 0 14 (nth src 2))))
            (let ((i 0))
              (for-each (lambda (id) (table-set! *b-tex* i id) (set! i (+ i 1))) ids)))
          (set! *art-source* (if (string=? (cut-str (nth src 0) 5) "data/") "xcom" "sample"))
          (let ((bg (art-find-bg)))
            (set! *b-bg* (if (string=? bg "") 0 (bdy-frame bg (nth src 2))))))
        (begin
          (set! *art-source* "cc0")
          (set! *b-bg* 0)
          (let ((i 0))
            (while (< i 14)
              (let ((path (string-append "assets/battle/unit_"
                                         (if (< i 10) "0" "") (number->string i) ".png")))
                (table-set! *b-tex* i (texture-load path)))
              (set! i (+ i 1)))))))
  (table-count *b-tex*))

(define (battle-art-name)
  (cond ((string=? *art-source* "xcom") "ГРАФИКА X-COM (PCK)")
        ((string=? *art-source* "sample") "PCK (ПРОБНЫЙ НАБОР)")
        (else "CC0 СПРАЙТЫ")))
