;; test-canvas.lisp - Tests for the canvas and Braille renderer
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

;; Canvas basics
(let* ((c (canvas-make 100 100))
       (c2 (canvas-add-segment c 0 0 10 10 nil)))
  (assert-equal 0 (length (canvas-segments c)) "empty canvas has no segments")
  (assert-equal 1 (length (canvas-segments c2)) "add-segment adds a segment")
  (assert-equal 0 (length (canvas-segments c)) "add-segment is functional"))

;; Bounds
(let* ((c (canvas-add-segment (canvas-make 200 200) -10 -20 30 40 nil)))
  (assert-equal '(-10 -20 30 40) (canvas-bounds c) "bounds of one segment"))
(let* ((c (canvas-make 200 200))
       (c (canvas-add-segment c 0 0 10 10 nil))
       (c (canvas-add-segment c 20 20 -30 -40 nil)))
  (assert-equal '(-30 -40 20 20) (canvas-bounds c)
   "bounds cover both endpoints of every segment"))

(assert-equal nil (canvas-bounds (canvas-make 10 10)) "bounds of empty canvas")

;; Rasterize: horizontal line through the centre sets centre-row pixels
(let* ((c (canvas-add-segment (canvas-make 100 100) -50 0 50 0 nil))
       (g (canvas-rasterize c 20 20))
       (centre-row (vector-ref g 10)))
  (assert-equal 1 (vector-ref centre-row 10) "centre pixel set")
  (assert-equal 1 (vector-ref centre-row 0) "left edge pixel set")
  (assert-equal 1 (vector-ref centre-row 19) "right edge pixel set")
  (assert-equal 0 (vector-ref (vector-ref g 0) 10) "top row empty"))

;; Rasterize: diagonal line sets pixels at both ends (Bresenham terminates)
(let* ((c (canvas-add-segment (canvas-make 100 100) -50 -50 50 50 nil))
       (g (canvas-rasterize c 20 20)))
  (assert-equal 1 (vector-ref (vector-ref g 19) 0) "diagonal bottom-left set")
  (assert-equal 1 (vector-ref (vector-ref g 0) 19) "diagonal top-right set"))

;; Braille output: correct shape, and a vertical line produces braille
(let* ((c (canvas-add-segment (canvas-make 100 100) 0 -50 0 50 nil))
       (lines (canvas->braille-lines c 10 5)))
  (assert-equal 5 (length lines) "braille line count")
  (assert-equal 10 (length (car lines)) "braille line is 10 codepoints")
  ;; The vertical line should make at least one cell non-blank (not U+2800)
  (assert-equal #t
   (not (equal? (car lines) "⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀"))
   "vertical line renders non-blank braille"))

;; Braille output: empty canvas is all blank braille (U+2800)
(let ((lines (canvas->braille-lines (canvas-make 10 10) 4 2)))
  (assert-equal '("⠀⠀⠀⠀" "⠀⠀⠀⠀") lines "empty canvas is blank braille"))

;; Turtle marker: Mikro-Logo's little open arrowhead is an overlay, drawn
;; on top of the canvas at the turtle's pose and never added to segments.
(let* ((c (canvas-make 100 100))
       (blank (canvas->braille-lines c 10 5))
       (up (canvas->braille-lines c 10 5 (list 0 0 0)))
       (up2 (canvas->braille-lines c 10 5 (list 0 0 0)))
       (right (canvas->braille-lines c 10 5 (list 0 0 90))))
  (assert-equal #t (not (equal? up blank))
   "turtle marker renders on an empty canvas")
  (assert-equal #t (eq? up up2) "marker braille is memoized by pose value")
  (assert-equal #t (not (equal? up right))
   "a different heading re-encodes the marker")
  (assert-equal 0 (length (canvas-segments c))
   "the marker is not a canvas segment"))

;; The marker is an open arrowhead pointing along the heading: with
;; heading 0 (up) both arms sit below the tip; heading 180 (down) puts
;; them above. A 21x21 grid over a 100x100 canvas has a 3-dot arm.
(let* ((c (canvas-make 100 100))
       (up (canvas-rasterize c 21 21 (list 0 0 0)))
       (down (canvas-rasterize c 21 21 (list 0 0 180))))
  (assert-equal 1 (vector-ref (vector-ref up 13) 12)
   "heading-up marker has a right arm below the tip")
  (assert-equal 1 (vector-ref (vector-ref up 13) 7)
   "heading-up marker has a left arm below the tip")
  (assert-equal 0 (vector-ref (vector-ref up 7) 12)
   "heading-up marker has no arm above the tip")
  (assert-equal 1 (vector-ref (vector-ref down 8) 12)
   "heading-down marker has a right arm above the tip")
  (assert-equal 1 (vector-ref (vector-ref down 8) 7)
   "heading-down marker has a left arm above the tip"))

;; The Braille memo returns the same list for the same immutable canvas/size
(let* ((c (canvas-add-segment (canvas-make 100 100) 0 -50 0 50 nil))
       (a (canvas->braille-lines c 10 5))
       (b (canvas->braille-lines c 10 5)))
  (assert-equal #t (eq? a b) "braille output is memoized")
  (assert-equal #t (not (eq? a (canvas->braille-lines c 10 4)))
   "a different size re-encodes braille"))

;; Sixel band rasterization packs the same pixels as the dot grid: bit K of
;; band B is dot row 6B+K, row 0 at the top. This is the representation the
;; sixel encoder reads, so it must agree with Braille's rasterizer dot for
;; dot, including the turtle marker overlay.
(defun test-band->grid (bands rows cols)
  (let* ((grid (make-vector rows 0)))
    (do ((r 0 (+ r 1))) ((>= r rows))
      (vector-set! grid r (make-vector cols 0)))
    (do ((b 0 (+ b 1))) ((>= b (length bands)))
      (let* ((band (vector-ref bands b)))
        (do ((x 0 (+ x 1))) ((>= x cols))
          (let* ((bits (vector-ref band x)))
            (do ((k 0 (+ k 1))) ((>= k 6))
              (let* ((row (+ (* b 6) k)))
                (when (and (< row rows) (not (= 0 (logand bits (ash 1 k)))))
                  (vector-set! (vector-ref grid row) x 1))))))))
    grid))

(let* ((c
        (canvas-add-segment
         (canvas-add-segment (canvas-make 100 100)
          -50 -50 20 40 nil)
         10 -20 45 30 nil))
       (raster (canvas-rasterize-bands c 31 23 (list 5 -5 60)))
       (bands (car raster))
       (xmin (cadr raster))
       (xmax (caddr raster))
       (rows 23)
       (cols 31))
  (assert-equal (canvas-rasterize c cols rows (list 5 -5 60))
   (test-band->grid bands rows cols)
   "band raster matches the dot grid")
  ;; xmin/xmax must be exactly the first and last set column of each band.
  (let ((ok #t))
    (do ((b 0 (+ b 1))) ((>= b (length bands)))
      (let* ((band (vector-ref bands b))
             (lo (vector-ref xmin b))
             (hi (vector-ref xmax b))
             (seen-lo -1)
             (seen-hi -1))
        (do ((x 0 (+ x 1))) ((>= x cols))
          (when (not (= 0 (vector-ref band x)))
            (when (< seen-lo 0) (set! seen-lo x))
            (set! seen-hi x)))
        (when (or (not (= lo seen-lo)) (not (= hi seen-hi))) (set! ok #f))))
    (assert-equal #t ok "band bounds are the set columns")))
(let* ((raster (canvas-rasterize-bands (canvas-make 100 100) 31 23 nil)))
  (assert-equal #t
   (equal? (test-band->grid (car raster) 23 31)
    (canvas-rasterize (canvas-make 100 100) 31 23))
   "empty canvas band raster is blank")
  (assert-equal #t
   (and (= -1 (vector-ref (cadr raster) 0))
        (= -1 (vector-ref (caddr raster) 0)))
   "an empty band has no bounds"))

;; 13 pixels is three bands (two full rows of six plus a partial one), and
;; a dot on the last row lands in the partial band, not off the end.
(let* ((c (canvas-add-segment (canvas-make 100 100) 0 -50 0 50 nil))
       (raster (canvas-rasterize-bands c 10 13 nil)))
  (assert-equal 3 (length (car raster))
   "13 pixels make three sixel bands")
  (assert-equal 63 (vector-ref (vector-ref (car raster) 1) 4)
   "the centred vertical line fills its six-pixel band column"))
(let* ((raster
        (canvas-rasterize-bands (canvas-make 100 100) 10 13
         (list 0 -66 0))))
  (assert-equal 1 (logand 1 (vector-ref (vector-ref (car raster) 2) 4))
   "the bottom row lands in the partial band"))

(format #t "~%Passed: ~a, Failed: ~a~%" passed failed)

(if (> failed 0) (exit 1) (exit 0))
