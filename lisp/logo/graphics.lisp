;; graphics.lisp - Terminal graphics backends
;;
;; The canvas (canvas.lisp) is backend-independent. This module turns a
;; canvas into bytes for a specific terminal:
;;
;;   canvas   Braille text (U+2800). Works in EVERY terminal, including the
;;            RC759's spiritual successors. Default and fallback.
;;   sixel    DCS sixel bitmap (binary alpha, palette). Implemented here.
;;            portty (via coffer) decodes it; see
;;            portty/docs/inline-image-architecture.md.
;;   kitty    Kitty graphics protocol (APC G). PLANNED: raw RGB(A) pixels
;;            (f=24/32) as base64, so no PNG is needed. Ditty 0.8 has
;;            base64-encode for byte vectors. See docs/UPSTREAM.md #6.
;;   iterm2   iTerm2 inline images (OSC 1337, base64 of an image file).
;;            PLANNED, same base64 need as kitty plus a simple image
;;            encoder (PNG stored blocks or BMP). iTerm2 may also render
;;            the sixel backend.
;;
;; Capability detection is delegated to Ditty's `terminal` library, which
;; probes the terminal (DA1, XTSMGRAPHICS, CSI 14/16 t) and folds in the
;; environment (PORTTY=1 is set by portty's PTY layer, KITTY_WINDOW_ID by
;; kitty, TERM_PROGRAM by iTerm2). Inside the TUI the answer arrives as a
;; `capabilities` message and the model keeps the alist; headless code uses
;; the env-only fallback `terminal-capabilities-from-replies` with no
;; replies, which does no I/O. Logo never queries or polls the terminal
;; itself; see docs/UPSTREAM.md #5.
;;
;; Internal file: loaded by logo.lisp into the `logo` package.
(provide 'logo-graphics)

;; ---------------------------------------------------------------------------
;; Capabilities (pure functions over a Ditty capabilities alist)
;; ---------------------------------------------------------------------------
;; A Ditty capabilities alist (terminal-capabilities-from-replies) has the
;; keys sixel kitty-graphics iterm2-images kitty-keyboard pixel-size
;; cell-size source. These helpers translate it to/from Logo's own shape so
;; the TUI and headless paths share one code path.
(defun logo-graphics-capabilities-from (caps)
  "Return Logo's graphics capability alist from CAPS, a Ditty terminal
   capabilities alist:
   (:sixel . #t/#f) (:kitty . #t/#f) (:iterm2 . #t/#f) (:canvas . #t)"
  (list (cons 'sixel (if (cdr (assoc 'sixel caps)) #t #f))
   (cons 'kitty (if (cdr (assoc 'kitty-graphics caps)) #t #f))
   (cons 'iterm2 (if (cdr (assoc 'iterm2-images caps)) #t #f))
   (cons 'canvas #t)))

(defun logo-graphics-backend-from (caps)
  "Return the best graphics backend symbol for CAPS, a Ditty terminal
   capabilities alist. Prefers sixel (real pixels in portty), else canvas."
  (if (cdr (assoc 'sixel caps)) 'sixel 'canvas))

(defun logo-graphics-cell-size (caps)
  "Return the terminal cell size (width . height) in pixels from CAPS,
   or nil when the terminal does not report one."
  (cdr (assoc 'cell-size caps)))

(defun logo-graphics-pixel-size (caps)
  "Return the terminal size (width . height) in pixels from CAPS, or nil
   when the terminal does not report one."
  (cdr (assoc 'pixel-size caps)))

(defun logo-graphics-capabilities ()
  "Return an alist of graphics capabilities for the current terminal:
   (:sixel . #t/#f) (:kitty . #t/#f) (:iterm2 . #t/#f) (:canvas . #t)
   Pure and I/O-free: the environment only, no terminal query."
  (logo-graphics-capabilities-from
   (terminal:terminal-capabilities-from-replies nil)))

(defun logo-graphics-backend ()
  "Return the best graphics backend symbol for this terminal.
   Prefers sixel (real pixels in portty), else canvas. Pure: no I/O."
  (logo-graphics-backend-from (terminal:terminal-capabilities-from-replies nil)))

(defun logo-graphics-sixel-size (&optional default-w default-h)
  "Return the terminal's pixel size (width . height) for a sixel image,
   or (DEFAULT-W . DEFAULT-H) (480x360 when omitted) when it is unknown."
  (let ((pixel
         (logo-graphics-pixel-size
          (terminal:terminal-capabilities-from-replies nil))))
    (if pixel pixel (cons (or default-w 480) (or default-h 360)))))

(defun logo-render (canvas backend cols rows &optional pixel-w pixel-h marker)
  "Render CANVAS with BACKEND. COLS/ROWS are character cells for canvas;
   PIXEL-W/PIXEL-H are pixels for sixel. MARKER, when given, is the
   turtle pose drawn on top. Returns a string, or nil if the backend is
   not yet implemented (kitty, iterm2)."
  (cond
    ((eq? backend 'canvas) (canvas->braille-lines canvas cols rows marker))
    ((eq? backend 'sixel)
     (logo-render-sixel canvas (or pixel-w 480) (or pixel-h 360) marker))
    ((or (eq? backend 'kitty) (eq? backend 'iterm2)) nil)
    (#t (error (format nil "unknown graphics backend: ~a" backend)))))

;; ---------------------------------------------------------------------------
;; Sixel encoder
;; ---------------------------------------------------------------------------
;; One-entry memo: the TUI asks for the same picture on every keystroke.
;; Canvases are immutable values, so `eq?' on the canvas plus the marker
;; pose value is enough.
(define *logo-sixel-cache* nil)

(defun logo-render-sixel (canvas width height &optional marker)
  "Encode CANVAS as a DCS sixel string of WIDTH x HEIGHT pixels.
   Single-color palette (index 1 = white, transparent background).
   MARKER, when given, is the turtle pose drawn on top.
   Includes the Pan/Pad raster attributes (\"1;1;W;H) so coffer clamps
   the image to its declared size instead of rounding up to 6-row bands.
   Memoized on (CANVAS WIDTH HEIGHT MARKER); a canvas is immutable."
  (let ((memo *logo-sixel-cache*))
    (if
      (and memo (eq? (car memo) canvas) (= (cadr memo) width)
           (= (caddr memo) height) (equal? (cadddr memo) marker))
      (list-ref memo 4)
      (let ((s (logo-sixel-encode canvas width height marker)))
        (set! *logo-sixel-cache* (list canvas width height marker s))
        s))))

(defun logo-sixel-encode (canvas width height marker)
  "Encode CANVAS as a DCS sixel string. Internal: see `logo-render-sixel'."
  (let* ((grid (canvas-rasterize canvas width height marker))
         (out (open-output-string))
         (bands
          (+ (quotient height 6) (if (= 0 (modulo height 6)) 0 1))))
    (port-write-string out "\033P9;1;0q") ; DCS, sixel, no scrolling
    (port-write-string out "\"1;1;")
    (port-write-string out (number->string width))
    (port-write-string out ";")
    (port-write-string out (number->string height))
    (port-write-string out "#1;2;100;100;100#1") ; palette 1 = white
    (do ((band 0 (+ band 1))) ((>= band bands))
      (logo-sixel-write-band out grid band width height)
      ;; Sixel bands are 6 pixels tall; `-' advances to the next one.
      (when (< (+ band 1) bands) (port-write-string out "-")))
    (port-write-string out "\033\\") ; ST
    (get-output-string out)))

(defun logo-sixel-write-run (out ch count)
  "Write COUNT copies of sixel character CH to OUT, using !N run lengths."
  (when (> count 0)
    (if (> count 3)
      (progn (port-write-string out "!")
        (port-write-string out (number->string count))
        (port-write-char out ch))
      (do ((i 0 (+ i 1))) ((>= i count)) (port-write-char out ch)))))

(defun logo-sixel-write-band (out grid band width height)
  "Write one sixel band of GRID to OUT.
   Trailing empty columns are dropped; blank runs inside the picture are
   run-length encoded. All six row vectors are looked up once per band."
  (let* ((y0 (* band 6))
         (y1 (+ y0 1))
         (y2 (+ y0 2))
         (y3 (+ y0 3))
         (y4 (+ y0 4))
         (y5 (+ y0 5))
         (r0 (if (< y0 height) (vector-ref grid y0) nil))
         (r1 (if (< y1 height) (vector-ref grid y1) nil))
         (r2 (if (< y2 height) (vector-ref grid y2) nil))
         (r3 (if (< y3 height) (vector-ref grid y3) nil))
         (r4 (if (< y4 height) (vector-ref grid y4) nil))
         (r5 (if (< y5 height) (vector-ref grid y5) nil)))
    (let loop ((x 0)
               (blank 0)
               (ch #f)
               (n 0))
      (if (>= x width)
        (when ch (logo-sixel-write-run out ch n)) ; trailing blanks dropped
        (let* ((bits 0))
          (when (and r0 (= (vector-ref r0 x) 1)) (set! bits (+ bits 1)))
          (when (and r1 (= (vector-ref r1 x) 1)) (set! bits (+ bits 2)))
          (when (and r2 (= (vector-ref r2 x) 1)) (set! bits (+ bits 4)))
          (when (and r3 (= (vector-ref r3 x) 1)) (set! bits (+ bits 8)))
          (when (and r4 (= (vector-ref r4 x) 1)) (set! bits (+ bits 16)))
          (when (and r5 (= (vector-ref r5 x) 1)) (set! bits (+ bits 32)))
          (let ((c (code-char (+ 63 bits))))
            (if (char=? c #\?)
              (progn (when ch (logo-sixel-write-run out ch n))
                (loop (+ x 1) (+ blank 1) #f 0))
              (progn (when (> blank 0) (logo-sixel-write-run out #\? blank))
                (if (and ch (char=? c ch))
                  (loop (+ x 1) 0 ch (+ n 1))
                  (progn (when ch (logo-sixel-write-run out ch n))
                    (loop (+ x 1) 0 c 1)))))))))))
