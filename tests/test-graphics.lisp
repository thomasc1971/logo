;; test-graphics.lisp - Tests for graphics backends and capability detection
(define *test-dir* (or (file-name-directory *load-pathname*) ""))

(set! *load-path* (cons (concat *test-dir* "../lisp/") *load-path*))

(require 'logo)

(use-package 'logo)

(define passed 0)

(define failed 0)

(defun assert-equal (expected actual description)
  (if (equal? expected actual)
    (progn (format #t "PASS: ~a~%" description) (set! passed (+ passed 1)))
    (progn (format #t "FAIL: ~a~%" description)
      (format #t "  Expected: ~s~%" expected)
      (format #t "  Actual:   ~s~%" actual)
      (set! failed (+ failed 1)))))

(defun assert-true (actual description)
  (assert-equal #t (if actual #t #f) description))

;; Minimal sixel reader for the encoder tests: find a substring, expand !N
;; runs, and split the payload into sixel bands.
(defun test-substring-index (needle haystack)
  (let loop ((i 0))
    (if (> (+ i (length needle)) (length haystack))
      nil
      (if (equal? (substring haystack i (+ i (length needle))) needle)
        i
        (loop (+ i 1))))))

(defun test-sixel-body (s)
  (let ((start (test-substring-index "100#1" s)))
    (substring s (+ start 5) (- (length s) 2))))

(defun test-sixel-expand (line)
  (let ((out (open-output-string)))
    (let loop ((i 0))
      (if (>= i (length line))
        (get-output-string out)
        (if (char=? (string-ref line i) #\!)
          (let parse ((j (+ i 1))
                      (n 0)
                      (digits #f))
            (if (and (< j (length line)) (char-numeric? (string-ref line j)))
              (parse (+ j 1)
               (+ (* n 10) (- (char-code (string-ref line j)) 48))
               #t)
              (progn
                (when (and digits (< j (length line)))
                  (do ((k 0 (+ k 1))) ((>= k n))
                    (port-write-char out (string-ref line j))))
                (loop (+ j 1)))))
          (progn (port-write-char out (string-ref line i)) (loop (+ i 1))))))))

(defun test-sixel-band-nonblank? (line)
  (let ((expanded (test-sixel-expand line)))
    (let loop ((i 0))
      (cond
        ((>= i (length expanded)) #f)
        ((not (char=? (string-ref expanded i) #\?)) #t)
        (#t (loop (+ i 1)))))))

(defun test-sixel-first-band (s)
  (let loop ((bands (string-split (test-sixel-body s) "-"))
             (i 0))
    (cond
      ((null? bands) nil)
      ((test-sixel-band-nonblank? (car bands)) i)
      (#t (loop (cdr bands) (+ i 1))))))

;; Capability detection always offers the canvas backend
(let ((caps (logo-graphics-capabilities)))
  (assert-true (cdr (assoc 'canvas caps)) "canvas capability present")
  (assert-true (member (logo-graphics-backend) '(canvas sixel kitty iterm2))
   "backend is a known symbol"))

;; Pure translation from a Ditty capabilities alist (as delivered by the
;; TUI's `capabilities` message, or by the headless env-only fallback)
(define *fake-caps*
  (list (cons 'sixel #t) (cons 'kitty-graphics nil) (cons 'iterm2-images nil)
   (cons 'kitty-keyboard 1) (cons 'pixel-size (cons 800 600))
   (cons 'cell-size (cons 10 20)) (cons 'source "query")))

(define *empty-caps*
  (list (cons 'sixel nil) (cons 'kitty-graphics nil) (cons 'iterm2-images nil)
   (cons 'kitty-keyboard nil) (cons 'pixel-size nil) (cons 'cell-size nil)
   (cons 'source "none")))

(let ((caps (logo-graphics-capabilities-from *fake-caps*)))
  (assert-equal 'sixel (logo-graphics-backend-from *fake-caps*)
   "backend-from picks sixel")
  (assert-equal #t (cdr (assoc 'sixel caps)) "capabilities-from maps sixel")
  (assert-equal #f (cdr (assoc 'kitty caps)) "capabilities-from maps kitty")
  (assert-equal #t (cdr (assoc 'canvas caps)) "capabilities-from keeps canvas"))

(assert-equal (cons 10 20) (logo-graphics-cell-size *fake-caps*)
 "cell size comes from cell-size")
(assert-equal (cons 800 600) (logo-graphics-pixel-size *fake-caps*)
 "pixel size comes from pixel-size")
(assert-equal nil (logo-graphics-cell-size *empty-caps*)
 "cell size is nil when unreported")
(assert-equal 'canvas (logo-graphics-backend-from *empty-caps*)
 "backend-from falls back to canvas")

;; Sixel encoder: DCS intro, Pan/Pad raster attributes, ST terminator
;; (exact substring comparisons; string-prefix? would also work)
(let* ((c (canvas-add-segment (canvas-make 100 100) -50 -50 50 50 nil))
       (sixel (logo-render-sixel c 60 60)))
  (assert-equal "\033P" (substring sixel 0 2) "sixel starts with DCS")
  (assert-true (string-contains? sixel "\"1;1;60;60")
   "sixel has Pan/Pad 60x60")
  (assert-true (string-contains? sixel "#1;2;100;100;100")
   "sixel defines palette colour 1")
  (assert-equal "\033\\" (substring sixel (- (length sixel) 2))
   "sixel ends with ST"))

;; Sixel geometry: a centred horizontal line belongs to the second band.
;; `-' advances to the next sixel band; `$' (the old bug) did not, so every
;; band was painted into the first 6-pixel strip.
(let* ((c (canvas-add-segment (canvas-make 100 100) -25 0 25 0 nil))
       (sixel (logo-render-sixel c 12 12))
       (body (test-sixel-body sixel)))
  (assert-equal nil (test-substring-index "$" sixel)
   "sixel uses no graphics-carriage-return separators")
  (assert-equal 2 (length (string-split body "-"))
   "12 pixels are two sixel bands")
  (assert-equal 1 (test-sixel-first-band sixel)
   "the centred line lands in band 1, not band 0"))

;; The sixel memo returns the same string for the same immutable canvas/size
(let* ((c (canvas-add-segment (canvas-make 100 100) 0 -50 0 50 nil))
       (a (logo-render-sixel c 12 12))
       (b (logo-render-sixel c 12 12)))
  (assert-true (eq? a b) "sixel output is memoized")
  (assert-true (not (eq? a (logo-render-sixel c 12 18)))
   "a different size re-encodes"))

;; The turtle marker is an overlay, so a pose on an empty canvas still
;; needs a sixel picture; value equality keeps typing from re-encoding it.
(let* ((c (canvas-make 100 100))
       (up (logo-render-sixel c 60 60 (list 0 0 0)))
       (up2 (logo-render-sixel c 60 60 (list 0 0 0)))
       (right (logo-render-sixel c 60 60 (list 0 0 90)))
       (blank (logo-render-sixel c 60 60)))
  (assert-true (not (null? (test-sixel-first-band up)))
   "a turtle marker alone paints sixel pixels")
  (assert-equal #t (eq? up up2)
   "marker sixel is memoized by pose value")
  (assert-equal #t (not (equal? up right))
   "a different heading re-encodes the marker")
  (assert-true (not (equal? up blank))
   "the marker changes an empty sixel picture"))

;; logo-render dispatch
(let* ((c (canvas-add-segment (canvas-make 100 100) 0 0 0 50 nil)))
  (assert-equal 5 (length (logo-render c 'canvas 10 5)) "render canvas lines")
  (assert-equal "\033P" (substring (logo-render c 'sixel 10 5) 0 2)
   "render sixel dispatch")
  (assert-equal nil (logo-render c 'kitty 10 5) "render kitty is planned (nil)")
  (assert-equal nil (logo-render c 'iterm2 10 5)
   "render iterm2 is planned (nil)")
  (assert-equal #t
   (not
    (equal? (logo-render c 'canvas 10 5 nil nil (list 0 0 0))
     (logo-render c 'canvas 10 5)))
   "logo-render passes the turtle marker to the canvas backend"))

;; Incremental raster cache: segment lists are prepended, so an extended
;; canvas shares its tail with the previous one and the encoder only draws
;; the new segments. The bytes must match a fresh encode exactly.
(let* ((c1 (canvas-add-segment (canvas-make 100 100) -50 -50 50 50 nil))
       (c2 (canvas-add-segment c1 0 -50 0 50 nil))
       (c3 (canvas-add-segment c2 -40 20 40 20 nil)))
  (logo-render-sixel c1 120 90 (list 0 0 0)) ; seed the raster cache
  (assert-equal (logo-sixel-encode c2 120 90 (list 5 -5 45))
   (logo-render-sixel c2 120 90 (list 5 -5 45))
   "an extended canvas renders like a fresh encode")
  (assert-equal (logo-sixel-encode c3 120 90 nil)
   (logo-render-sixel c3 120 90)
   "a second extension renders like a fresh encode")
  (assert-equal (logo-sixel-encode c1 120 90 nil)
   (logo-render-sixel c1 120 90)
   "going back to an ancestor re-rasterizes"))

;; The turtle marker is an overlay: drawing it must not leave it in the
;; cached canvas raster, so a later marker-less render is still clean.
(let* ((c (canvas-add-segment (canvas-make 100 100) 0 0 50 0 nil))
       (marked (logo-render-sixel c 120 90 (list 0 0 0)))
       (clean (logo-render-sixel c 120 90)))
  (assert-equal (logo-sixel-encode c 120 90 nil) clean
   "the marker overlay leaves the canvas raster cache clean")
  (assert-true (not (equal? marked clean))
   "the marker changes the cached canvas render"))

;; A resize is a cache miss (the picture is scaled differently).
(let* ((c (canvas-add-segment (canvas-make 100 100) -20 -20 30 15 nil))
       (small (logo-render-sixel c 60 40))
       (large (logo-render-sixel c 120 80)))
  (assert-equal (logo-sixel-encode c 120 80 nil) large
   "a resize re-rasterizes instead of reusing bands")
  (assert-true (not (equal? small large)) "a resize changes the picture"))

;; CLEAR makes a canvas that is not an extension of the cached one.
(let* ((c (canvas-add-segment (canvas-make 100 100) -20 -20 30 15 nil))
       (drawn (logo-render-sixel c 120 90))
       (cleared (canvas-clear c)))
  (assert-equal (logo-sixel-encode cleared 120 90 nil)
   (logo-render-sixel cleared 120 90)
   "a cleared canvas re-rasterizes")
  (assert-true (not (equal? drawn (logo-render-sixel cleared 120 90)))
   "clearing changes the picture"))

(format #t "~%Passed: ~a, Failed: ~a~%" passed failed)

(if (> failed 0) (exit 1) (exit 0))
