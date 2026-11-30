;; bench-sixel.lisp - Headless timing for the sixel render path
;;
;; Not part of `make check` (slow): run with
;;
;;   make bench-sixel
;;   DITTY_LISP_PATH="$PWD/lisp" ditty tests/bench-sixel.lisp
;;
;; The TUI renders one sixel picture per command. The costs are:
;;   raster  canvas segments -> six-row band columns
;;   encode  band columns -> DCS payload
;; and both are cached: the final string by canvas/marker, the raster by
;; canvas, extended incrementally when only new segments were added. This
;; prints a few representative cases. For a breakdown, wrap a case in
;; `(profile-start)' / `(profile-stop)' and print `(profile-report)'.

(define *bench-dir* (or (file-name-directory *load-pathname*) ""))

(set! *load-path* (cons (concat *bench-dir* "../lisp/") *load-path*))

(require 'logo)

(use-package 'logo)

(defun bench-time (label thunk reps)
  (let* ((start (current-time-ms)))
    (do ((i 0 (+ i 1))) ((>= i reps)) (thunk))
    (let* ((elapsed (- (current-time-ms) start)))
      (format #t "~a: ~a ms/iter (~a reps)~%" label (/ elapsed reps) reps))))

(defun bench-canvas (n size)
  "A N-chord drawing in a SIZE x SIZE logical canvas."
  (let* ((c (canvas-make size size)))
    (do ((i 0 (+ i 1))) ((>= i n))
      (let* ((a (* 2.0 logo-pi (/ i n)))
             (b (* 2.0 logo-pi (/ (* i 7) n)))
             (r (* 0.45 size)))
        (set! c
         (canvas-add-segment c (* r (cos a)) (* r (sin a)) (* r (cos b))
          (* r (sin b)) nil))))
    c))

(define small (bench-canvas 5 200))
(define medium (bench-canvas 200 200))
(define large (bench-canvas 1000 200))

(format #t "~%-- fresh sixel render (no cache) --~%")
(bench-time "  5 segments, 800x480"
            (lambda () (logo-sixel-encode small 800 480 nil)) 5)
(bench-time "  200 segments, 800x480"
            (lambda () (logo-sixel-encode medium 800 480 nil)) 3)
(bench-time "  1000 segments, 800x480"
            (lambda () (logo-sixel-encode large 800 480 nil)) 2)

(format #t "~%-- cached re-render (typing: same canvas, same marker) --~%")
(logo-render-sixel medium 800 480 (list 0 0 0))
(bench-time "  200 segments"
            (lambda () (logo-render-sixel medium 800 480 (list 0 0 0))) 10)

(format #t "~%-- one interactive frame: one new segment + moved marker --~%")
(let* ((_ (logo-render-sixel medium 800 480 (list 0 0 0)))
       (c (canvas-add-segment medium -90.0 -45.0 90.0 45.0 nil))
       (start (current-time-ms)))
  (logo-render-sixel c 800 480 (list 10.0 10.0 45))
  (format #t "  on 200 segments: ~a ms~%" (- (current-time-ms) start)))
(let* ((_ (logo-render-sixel large 800 480 (list 0 0 0)))
       (c (canvas-add-segment large -90.0 -45.0 90.0 45.0 nil))
       (start (current-time-ms)))
  (logo-render-sixel c 800 480 (list 10.0 10.0 45))
  (format #t "  on 1000 segments: ~a ms~%" (- (current-time-ms) start)))

(format #t "~%-- marker-only update (RT 90: canvas unchanged) --~%")
(logo-render-sixel medium 800 480 (list 0 0 0))
(let* ((start (current-time-ms)))
  (logo-render-sixel medium 800 480 (list 0 0 90))
  (format #t "  200 segments: ~a ms~%" (- (current-time-ms) start)))

(format #t "~%-- end to end: run a program, render its picture --~%")
(bench-time "  REPEAT 180 [FD 120 RT 137]"
            (lambda ()
              (let* ((state (logo-run "REPEAT 180 [FD 120 RT 137]" 200 200))
                     (canvas (turtle-canvas (logo-interp-turtle state))))
                (logo-sixel-encode canvas 800 480 nil)))
            2)
