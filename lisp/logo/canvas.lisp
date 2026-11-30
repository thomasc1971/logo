;; canvas.lisp - Drawing surface: segments, raster grid, Braille rendering
;;
;; A canvas is the terminal-independent record of everything the turtle has
;; drawn. It knows nothing about Logo and nothing about the terminal:
;; graphics backends (graphics.lisp) turn a canvas into bytes for a specific
;; terminal, and the TUI (tui.lisp) turns it into text lines.
;;
;; The turtle marker is not part of the canvas. The renderers take an
;; optional marker pose (X Y HEADING) and draw Mikro-Logo's little open
;; arrowhead over the segments, so PILIND's arrow leaves no trail when the
;; turtle moves (manual §4.2.4).
;;
;; Canvas representation (alist):
;;   (:width . W) (:height . H)        ; logical units, origin at centre
;;   (:segments . SEGMENTS)             ; list of (x1 y1 x2 y2 color)
;;   (:background . COLOR)              ; nil = terminal default
;;
;; Coordinates are Logo coordinates: x right, y up, origin centre.
;; Colors are (r g b) triples of 0..255, or nil for "current/default".
;;
;; Internal file: loaded by logo.lisp into the `logo` package.
(provide 'logo-canvas)

(defun canvas-make (width height &optional background)
  "Create an empty canvas WIDTH x HEIGHT logical units."
  (list (cons 'width width)
   (cons 'height height)
   (cons 'segments nil)
   (cons 'background background)))

(defun canvas-width (c) (cdr (assoc 'width c)))

(defun canvas-height (c) (cdr (assoc 'height c)))

(defun canvas-segments (c) (cdr (assoc 'segments c)))

(defun canvas-background (c) (cdr (assoc 'background c)))

(defun canvas-add-segment (c x1 y1 x2 y2 color)
  "Return a new canvas with segment (X1,Y1)-(X2,Y2) added.
   Segments are prepended: O(1), and the new list shares its tail with the
   old one, which lets the sixel raster cache draw only the new segments.
   Renderers paint every segment into one bitmap, so order does not matter."
  (let* ((seg (list x1 y1 x2 y2 color)))
    (list (cons 'width (canvas-width c))
     (cons 'height (canvas-height c))
     (cons 'segments (cons seg (canvas-segments c)))
     (cons 'background (canvas-background c)))))

(defun canvas-clear (c)
  "Return an empty canvas with the same size and background."
  (canvas-make (canvas-width c) (canvas-height c) (canvas-background c)))

(defun canvas-bounds (c)
  "Return (minx miny maxx maxy) over all segment endpoints, or nil if empty."
  (let* ((segs (canvas-segments c)))
    (if (null? segs)
      nil
      (let loop ((rest segs)
                 (minx (car (car segs)))
                 (miny (cadr (car segs)))
                 (maxx (car (car segs)))
                 (maxy (cadr (car segs))))
        (if (null? rest)
          (list minx miny maxx maxy)
          (let* ((s (car rest))
                 (x1 (car s))
                 (y1 (cadr s))
                 (x2 (car (cddr s)))
                 (y2 (cadr (cddr s))))
            (loop (cdr rest)
             (min minx x1 x2)
             (min miny y1 y2)
             (max maxx x1 x2)
             (max maxy y1 y2))))))))

;; ---------------------------------------------------------------------------
;; Rasterization: Bresenham line on an integer dot grid
;; ---------------------------------------------------------------------------
(defun canvas-rasterize (c cols rows &optional marker)
  "Rasterize canvas C into a grid of COLS x ROWS dots (0/1).
   Returns a vector of ROWS vectors, each of COLS integers (0 or 1).
   Row 0 is the TOP of the picture (y-up Logo coords flipped).
   The canvas is scaled to fit, preserving aspect, centred.
   MARKER, when given, is a turtle pose (X Y HEADING) drawn as
   Mikro-Logo's little open arrowhead on top of the canvas."
  (let* ((w (canvas-width c))
         (h (canvas-height c))
         (grid (make-vector rows 0)))
    (do ((r 0 (+ r 1))) ((>= r rows))
      (vector-set! grid r (make-vector cols 0)))
    (let* ((scale (min (/ (- cols 1) (max w 1)) (/ (- rows 1) (max h 1)))))
      (let loop ((segs (canvas-segments c)))
        (if (null? segs)
          nil
          (let* ((s (car segs)))
            (canvas-plot-line grid cols rows
             (canvas-dot-x (car s) scale cols)
             (canvas-dot-y (cadr s) scale rows)
             (canvas-dot-x (car (cddr s)) scale cols)
             (canvas-dot-y (cadr (cddr s)) scale rows))
            (loop (cdr segs)))))
      (when (not (null? marker))
        (canvas-plot-turtle-marker grid cols rows scale marker))
      grid)))

(defun canvas-dot-x (x scale cols)
  "Map logical X to a dot column using SCALE on a grid COLS wide."
  (floor (+ (* x scale) (/ (- cols 1) 2))))

(defun canvas-dot-y (y scale rows)
  "Map logical Y to a dot row using SCALE on a ROWS-high grid."
  (floor (+ (* y scale) (/ (- rows 1) 2))))

;; Mikro-Logo draws the turtle as a little open arrowhead, not a filled
;; triangle: two short strokes from the tip, 45 degrees off the heading
;; (manual fig. 5 and fig. 18).
(define *canvas-turtle-marker-length* 15.0)

(defun canvas-plot-turtle-marker (grid cols rows scale marker)
  "Plot the turtle marker at MARKER = (X Y HEADING) into GRID.
   The two arms sit behind the tip, so the arrow points along HEADING."
  (let* ((x (car marker))
         (y (cadr marker))
         (heading (caddr marker))
         (length *canvas-turtle-marker-length*)
         (tip-x (canvas-dot-x x scale cols))
         (tip-y (canvas-dot-y y scale rows)))
    (let loop ((angles (list (+ heading 135) (+ heading 225))))
      (if (null? angles)
        grid
        (let* ((rad (logo-deg->rad (car angles)))
               (arm-x (+ x (* length (sin rad))))
               (arm-y (+ y (* length (cos rad)))))
          (canvas-plot-line grid cols rows tip-x tip-y
           (canvas-dot-x arm-x scale cols)
           (canvas-dot-y arm-y scale rows))
          (loop (cdr angles)))))))

(defun canvas-plot-line (grid cols rows x1 y1 x2 y2)
  "Plot a Bresenham line into GRID. Mutates the row vectors."
  (let* ((dx (abs (- x2 x1)))
         (dy (abs (- y2 y1)))
         (sx (if (< x1 x2) 1 -1))
         (sy (if (< y1 y2) 1 -1))
         (err (- dx dy)))
    (let loop ((x x1)
               (y y1)
               (err err))
      (let* ((row (- rows 1 y)))
        (when (and (>= row 0) (< row rows) (>= x 0) (< x cols))
          (vector-set! (vector-ref grid row) x 1)))
      (if (and (= x x2) (= y y2))
        grid
        ;; Classic Bresenham (err = dx - dy, dy positive): err accumulates
        ;; -dy on x-steps and +dx on y-steps. Both branches may fire
        ;; (a diagonal step); e2 == -dy / e2 == dx must step, hence >=/<=.
        (let* ((e2 (* 2 err))
               (err2 (if (>= e2 (- dy)) (- err dy) err))
               (nx (if (>= e2 (- dy)) (+ x sx) x))
               (err3 (if (<= e2 dx) (+ err2 dx) err2))
               (ny (if (<= e2 dx) (+ y sy) y)))
          (loop nx ny err3))))))

;; ---------------------------------------------------------------------------
;; Rasterization in sixel bands: six dot rows packed into one integer column
;; ---------------------------------------------------------------------------
;; The sixel protocol packs six vertical pixels into one character, so its
;; encoder wants band columns, not dot rows: reading six dot rows per column
;; and folding them into a character costs six vector lookups per pixel.
;; Packing the bits during rasterization costs one read-modify-write per dot
;; instead, and every encode after that reads one small integer per column.
;; Band B, column X holds dot rows 6B..6B+5, top to bottom, in bits 0..5 --
;; the sixel bit order. Only sixel uses bands; Braille uses the dot grid.
;;
;; `canvas-rasterize-bands' also returns the leftmost/rightmost used column
;; per band (-1 when the band is empty) so the encoder can skip blank margins
;; instead of walking the full terminal width for every band.
(defun canvas-band-scale (c cols rows)
  "Return the dot scale that fits canvas C into a COLS x ROWS band grid."
  (min (/ (- cols 1) (max (canvas-width c) 1))
   (/ (- rows 1) (max (canvas-height c) 1))))

(defun canvas-rasterize-bands (c cols rows &optional marker)
  "Rasterize canvas C into sixel bands of COLS x ROWS pixels.
   Returns (BANDS XMIN XMAX):
   BANDS is a vector of ceil(ROWS/6) vectors of COLS integers; band B,
   column X has dot row 6B+K in bit K (row 0 = the TOP, like sixel).
   XMIN/XMAX are vectors of the leftmost/rightmost set column per band,
   -1 when the band is empty. MARKER, when given, is the turtle pose drawn
   on top (see `canvas-plot-turtle-marker-bands')."
  (let* ((bands
          (make-vector
           (+ (quotient rows 6)
            (if (= 0 (remainder rows 6)) 0 1))
           0))
         (nbands (length bands))
         (xmin (make-vector nbands -1))
         (xmax (make-vector nbands -1))
         (scale (canvas-band-scale c cols rows)))
    (do ((b 0 (+ b 1))) ((>= b nbands))
      (vector-set! bands b (make-vector cols 0)))
    (let loop ((segs (canvas-segments c)))
      (if (null? segs)
        #t
        (progn
          (canvas-plot-segment-bands bands xmin xmax cols rows scale
           (car segs))
          (loop (cdr segs)))))
    (when (not (null? marker))
      (canvas-plot-turtle-marker-bands bands xmin xmax cols rows scale
       marker))
    (list bands xmin xmax)))

(defun canvas-plot-segment-bands (bands xmin xmax cols rows scale seg)
  "Plot one segment SEG of a canvas into BANDS at SCALE."
  (canvas-plot-band-line bands xmin xmax cols rows
   (canvas-dot-x (car seg) scale cols)
   (canvas-dot-y (cadr seg) scale rows)
   (canvas-dot-x (car (cddr seg)) scale cols)
   (canvas-dot-y (cadr (cddr seg)) scale rows)))

(defun canvas-plot-turtle-marker-bands (bands xmin xmax cols rows scale marker)
  "Plot the turtle marker at MARKER = (X Y HEADING) into BANDS.
   Same little open arrowhead as `canvas-plot-turtle-marker', for sixel."
  (let* ((x (car marker))
         (y (cadr marker))
         (heading (caddr marker))
         (arm-length *canvas-turtle-marker-length*)
         (tip-x (canvas-dot-x x scale cols))
         (tip-y (canvas-dot-y y scale rows)))
    (let loop ((angles (list (+ heading 135) (+ heading 225))))
      (if (null? angles)
        #t
        (let* ((rad (logo-deg->rad (car angles)))
               (arm-x (+ x (* arm-length (sin rad))))
               (arm-y (+ y (* arm-length (cos rad)))))
          (canvas-plot-band-line bands xmin xmax cols rows tip-x tip-y
           (canvas-dot-x arm-x scale cols)
           (canvas-dot-y arm-y scale rows))
          (loop (cdr angles)))))))

(defun canvas-plot-band-line (bands xmin xmax cols rows x1 y1 x2 y2)
  "Plot a Bresenham line into BANDS, updating XMIN/XMAX. Mutates BANDS.
   A line between two in-bounds dots never leaves the grid, so the common
   case skips the bounds check on every dot."
  (if
    (and (>= x1 0) (< x1 cols) (>= y1 0) (< y1 rows) (>= x2 0) (< x2 cols)
         (>= y2 0) (< y2 rows))
    (canvas-plot-band-line-in-bounds bands xmin xmax cols rows x1 y1 x2 y2)
    (canvas-plot-band-line-clipped bands xmin xmax cols rows x1 y1 x2 y2)))

(defun canvas-plot-band-line-in-bounds (bands xmin xmax cols rows x1 y1 x2 y2)
  "Plot a Bresenham line whose endpoints are known to be inside the grid."
  (let* ((dx (abs (- x2 x1)))
         (dy (abs (- y2 y1)))
         (sx (if (< x1 x2) 1 -1))
         (sy (if (< y1 y2) 1 -1))
         (err (- dx dy)))
    (let loop ((x x1)
               (y y1)
               (err err))
      (let* ((row (- rows 1 y))
             (band (quotient row 6))
             (bit (ash 1 (remainder row 6)))
             (vec (vector-ref bands band))
             (old (vector-ref vec x)))
        (vector-set! vec x (logior old bit))
        (when (= old 0)
          (when (or (< (vector-ref xmin band) 0) (< x (vector-ref xmin band)))
            (vector-set! xmin band x))
          (when (> x (vector-ref xmax band)) (vector-set! xmax band x))))
      (if (and (= x x2) (= y y2))
        bands
        (let* ((e2 (* 2 err))
               (err2 (if (>= e2 (- dy)) (- err dy) err))
               (nx (if (>= e2 (- dy)) (+ x sx) x))
               (err3 (if (<= e2 dx) (+ err2 dx) err2))
               (ny (if (<= e2 dx) (+ y sy) y)))
          (loop nx ny err3))))))

(defun canvas-plot-band-line-clipped (bands xmin xmax cols rows x1 y1 x2 y2)
  "Plot a Bresenham line that may leave the grid, skipping outside dots."
  (let* ((dx (abs (- x2 x1)))
         (dy (abs (- y2 y1)))
         (sx (if (< x1 x2) 1 -1))
         (sy (if (< y1 y2) 1 -1))
         (err (- dx dy)))
    (let loop ((x x1)
               (y y1)
               (err err))
      (let* ((row (- rows 1 y)))
        (when (and (>= row 0) (< row rows) (>= x 0) (< x cols))
          (let* ((band (quotient row 6))
                 (bit (ash 1 (remainder row 6)))
                 (vec (vector-ref bands band))
                 (old (vector-ref vec x)))
            (vector-set! vec x (logior old bit))
            (when (= old 0)
              (when
                (or (< (vector-ref xmin band) 0) (< x (vector-ref xmin band)))
                (vector-set! xmin band x))
              (when (> x (vector-ref xmax band)) (vector-set! xmax band x))))))
      (if (and (= x x2) (= y y2))
        bands
        (let* ((e2 (* 2 err))
               (err2 (if (>= e2 (- dy)) (- err dy) err))
               (nx (if (>= e2 (- dy)) (+ x sx) x))
               (err3 (if (<= e2 dx) (+ err2 dx) err2))
               (ny (if (<= e2 dx) (+ y sy) y)))
          (loop nx ny err3))))))

(defun canvas-band-range (rows y1 y2)
  "Return (LO . HI), the inclusive band range a line between dot Y1 and Y2
   can touch, clamped to a ROWS-high grid. HI < LO when it is off-grid.
   Used to copy just the bands a new segment or the marker touches."
  (let* ((lo-row (min (- rows 1 y1) (- rows 1 y2)))
         (hi-row (max (- rows 1 y1) (- rows 1 y2)))
         (lo (max 0 (quotient lo-row 6)))
         (hi (min (- (quotient (+ rows 5) 6) 1) (quotient hi-row 6))))
    (cons lo hi)))

;; ---------------------------------------------------------------------------
;; Braille rendering: 2x4 dots per character cell (U+2800 block)
;; ---------------------------------------------------------------------------

;; Braille dot layout within a cell (col, row), origin top-left:
;;   (0,0)=bit0 (0,1)=bit1 (0,2)=bit2 (1,0)=bit3 (1,1)=bit4 (1,2)=bit5
;;   (0,3)=bit6 (1,3)=bit7
(define *braille-bits*
  (list (list 0 0 1) (list 0 1 2) (list 0 2 4) (list 1 0 8)
   (list 1 1 16) (list 1 2 32) (list 0 3 64) (list 1 3 128)))

;; The TUI asks for the same picture on every keystroke; canvases are
;; immutable values, so one entry keyed by `eq?' on the canvas plus the
;; marker pose value is enough.
(define *canvas-braille-cache* nil)

(defun canvas->braille-lines (c cols rows &optional marker)
  "Render canvas C as a list of ROWS strings, each of COLS Braille
   characters (2x4 dots per cell, so COLS*2 x ROWS*4 dots of resolution).
   MARKER, when given, is the turtle pose drawn on top of the canvas."
  (let ((memo *canvas-braille-cache*))
    (if
      (and memo (eq? (car memo) c) (= (cadr memo) cols) (= (caddr memo) rows)
           (equal? (cadddr memo) marker))
      (list-ref memo 4)
      (let ((lines (canvas-braille-lines c cols rows marker)))
        (set! *canvas-braille-cache* (list c cols rows marker lines))
        lines))))

(defun canvas-braille-lines (c cols rows &optional marker)
  "Render C as Braille lines. Internal: see `canvas->braille-lines'."
  (let* ((grid (canvas-rasterize c (* cols 2) (* rows 4) marker))
         (lines nil))
    (do ((r 0 (+ r 1))) ((>= r rows) (reverse lines))
      (let* ((line ""))
        (do ((col 0 (+ col 1))) ((>= col cols))
          (let* ((bits 0))
            (let loop ((dots *braille-bits*))
              (if (null? dots)
                nil
                (let* ((d (car dots)))
                  (when
                    (=
                     (vector-ref (vector-ref grid (+ (* r 4) (cadr d)))
                      (+ (* col 2) (car d))) 1)
                    (set! bits (+ bits (caddr d))))
                  (loop (cdr dots)))))
            (set! line (concat line (char->string (code-char (+ #x2800 bits)))))))
        (set! lines (cons line lines))))))
