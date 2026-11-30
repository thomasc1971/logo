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
;; Canvases are immutable values, so one-entry memos keyed by `eq?' on the
;; canvas are enough. Two caches:
;;
;;   *logo-sixel-cache*       (CANVAS WIDTH HEIGHT MARKER -> STRING)
;;       The final bytes. The TUI asks for the same picture on every
;;       keystroke, and this makes that free.
;;   *logo-sixel-band-cache*  (CANVAS WIDTH HEIGHT BANDS XMIN XMAX)
;;       The canvas raster without the turtle marker. Segments are
;;       prepended (canvas-add-segment), so a canvas that only adds drawing
;;       shares its segment-list tail with the previous one: the cache then
;;       copies just the bands the new segments touch and plots those,
;;       instead of re-rasterizing the whole picture. Published band
;;       vectors are never mutated -- every plot works on a fresh copy --
;;       so the cache can share untouched bands with its predecessor and
;;       with the marker overlay.
(define *logo-sixel-cache* nil)

(define *logo-sixel-band-cache* nil)

;; Character 63+n has pixel bits n (bit 0 = top row of the band).
(define *logo-sixel-chars*
  (let* ((chars (make-vector 64 #\?)))
    (do ((i 0 (+ i 1))) ((>= i 64))
      (vector-set! chars i (code-char (+ 63 i))))
    chars))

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
      (let* ((raster (logo-sixel-canvas-bands canvas width height))
             (shown
              (if (null? marker)
                raster
                (logo-sixel-bands-with-marker (car raster) (cadr raster)
                 (caddr raster) canvas width height marker)))
             (s
              (logo-sixel-encode-bands (car shown) (cadr shown) (caddr shown)
               width height)))
        (set! *logo-sixel-cache* (list canvas width height marker s))
        s))))

(defun logo-sixel-encode (canvas width height marker)
  "Encode CANVAS as a DCS sixel string. Internal: see `logo-render-sixel'.
   Uncached: used by tests and callers that want a fresh encode."
  (let* ((raster (canvas-rasterize-bands canvas width height marker)))
    (logo-sixel-encode-bands (car raster) (cadr raster) (caddr raster)
     width height)))

(defun logo-sixel-encode-bands (bands xmin xmax width height)
  "Encode BANDS (from `canvas-rasterize-bands') as a DCS sixel string.
   Each band is written from its first to its last used column, so blank
   margins cost nothing; blank runs inside the picture use !N."
  (let* ((out (open-output-string))
         (nbands (length bands)))
    (port-write-string out "\033P9;1;0q") ; DCS, sixel, no scrolling
    (port-write-string out "\"1;1;")
    (port-write-string out (number->string width))
    (port-write-string out ";")
    (port-write-string out (number->string height))
    (port-write-string out "#1;2;100;100;100#1") ; palette 1 = white
    (do ((band 0 (+ band 1))) ((>= band nbands))
      (let* ((lo (vector-ref xmin band))
             (hi (vector-ref xmax band)))
        (when (>= lo 0)
          ;; Columns left of the picture must still move the sixel cursor.
          (logo-sixel-write-run out #\? lo)
          (logo-sixel-write-band out (vector-ref bands band) lo hi)))
      ;; Sixel bands are 6 pixels tall; `-' advances to the next one.
      (when (< (+ band 1) nbands) (port-write-string out "-")))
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

(defun logo-sixel-write-band (out row lo hi)
  "Write columns LO..HI of band ROW to OUT, run-length encoded.
   Columns outside the band's used range are not visited at all, and runs
   are compared as pixel bits so the character lookup happens once per run.
   The run flush is inline: a dense picture starts a new run every column,
   so a helper call per run costs more than the run itself."
  (let* ((prev 0)
         (n 0)
         (have #f))
    (do ((x lo (+ x 1))) ((> x hi))
      (let* ((bits (vector-ref row x)))
        (if (and have (= bits prev))
          (set! n (+ n 1))
          (progn
            (when have
              (let ((ch (vector-ref *logo-sixel-chars* prev)))
                (if (> n 3)
                  (progn (port-write-string out "!")
                    (port-write-string out (number->string n))
                    (port-write-char out ch))
                  (do ((i 0 (+ i 1))) ((>= i n))
                    (port-write-char out ch)))))
            (set! prev bits)
            (set! n 1)
            (set! have #t)))))
    (when have
      (let ((ch (vector-ref *logo-sixel-chars* prev)))
        (if (> n 3)
          (progn (port-write-string out "!")
            (port-write-string out (number->string n))
            (port-write-char out ch))
          (do ((i 0 (+ i 1))) ((>= i n))
            (port-write-char out ch)))))))

;; ---------------------------------------------------------------------------
;; Sixel raster cache
;; ---------------------------------------------------------------------------
(defun logo-sixel-vector-copy (v)
  "Return a shallow copy of vector V."
  (let* ((n (length v))
         (copy (make-vector n 0)))
    (do ((i 0 (+ i 1))) ((>= i n))
      (vector-set! copy i (vector-ref v i)))
    copy))

(defun logo-sixel-band-copy (bands band cols)
  "Return a fresh copy of one band vector, COLS entries wide."
  (let* ((src (vector-ref bands band))
         (copy (make-vector cols 0)))
    (do ((x 0 (+ x 1))) ((>= x cols))
      (vector-set! copy x (vector-ref src x)))
    copy))

(defun logo-sixel-new-segments (new old)
  "Return the segments NEW has that OLD lacks, or nil when OLD is not a
   tail of NEW. OLD nil (an empty canvas) is a tail of every list."
  (let loop ((rest new)
             (acc nil))
    (cond
      ((eq? rest old) (reverse acc))
      ((null? rest) nil)
      (#t (loop (cdr rest) (cons (car rest) acc))))))

(defun logo-sixel-canvas-bands (canvas width height)
  "Return (BANDS XMIN XMAX) for CANVAS at WIDTH x HEIGHT pixels.
   Reuses the cached raster when CANVAS is the cached canvas, and extends
   it when CANVAS only adds segments (canvas-add-segment prepends and
   keeps the tail). Returns a fresh raster otherwise. The cached bands are
   never mutated, so the result may share band vectors with the cache."
  (let ((memo *logo-sixel-band-cache*))
    (if
      (and memo (eq? (car memo) canvas) (= (cadr memo) width)
           (= (caddr memo) height))
      (cdddr memo)
      (let ((new
             (and memo (= (cadr memo) width) (= (caddr memo) height)
                  (logo-sixel-new-segments (canvas-segments canvas)
                   (canvas-segments (car memo))))))
        (if (null? new)
          (let* ((raster (canvas-rasterize-bands canvas width height nil)))
            (set! *logo-sixel-band-cache*
             (list canvas width height (car raster) (cadr raster)
              (caddr raster)))
            raster)
          (let* ((old (cdddr memo))
                 (bands (logo-sixel-vector-copy (car old)))
                 (xmin (logo-sixel-vector-copy (cadr old)))
                 (xmax (logo-sixel-vector-copy (caddr old)))
                 (scale (canvas-band-scale canvas width height))
                 (nbands (length bands))
                 (copied (make-vector nbands #f)))
            ;; Copy every touched band before plotting any segment: copying
            ;; a band after plotting into it would erase the earlier plot.
            (let loop ((segs new))
              (if (null? segs)
                #t
                (let* ((seg (car segs))
                       (y1 (canvas-dot-y (cadr seg) scale height))
                       (y2 (canvas-dot-y (cadr (cddr seg)) scale height))
                       (range (canvas-band-range height y1 y2)))
                  (do ((b (car range) (+ b 1))) ((> b (cdr range)))
                    (when
                      (and (>= b 0) (< b nbands) (not (vector-ref copied b)))
                      (vector-set! copied b #t)
                      (vector-set! bands b
                       (logo-sixel-band-copy (car old) b width))))
                  (loop (cdr segs)))))
            (let loop ((segs new))
              (if (null? segs)
                #t
                (progn
                  (canvas-plot-segment-bands bands xmin xmax width height
                   scale (car segs))
                  (loop (cdr segs)))))
            (set! *logo-sixel-band-cache*
             (list canvas width height bands xmin xmax))
            (list bands xmin xmax)))))))

(defun logo-sixel-bands-with-marker
  (bands xmin xmax canvas width height marker)
  "Return a copy of BANDS with MARKER drawn on top.
   Only the bands the marker touches are copied; the rest are shared with
   the raster cache, which must stay free of the ephemeral turtle pose."
  (let* ((bands2 (logo-sixel-vector-copy bands))
         (xmin2 (logo-sixel-vector-copy xmin))
         (xmax2 (logo-sixel-vector-copy xmax))
         (scale (canvas-band-scale canvas width height))
         (x (car marker))
         (y (cadr marker))
         (heading (caddr marker))
         (arm-length *canvas-turtle-marker-length*)
         (tip-y (canvas-dot-y y scale height))
         (arm1-y
          (canvas-dot-y
           (+ y (* arm-length (cos (logo-deg->rad (+ heading 135)))))
           scale height))
         (arm2-y
          (canvas-dot-y
           (+ y (* arm-length (cos (logo-deg->rad (+ heading 225)))))
           scale height))
         (range
          (canvas-band-range height (min tip-y arm1-y arm2-y)
           (max tip-y arm1-y arm2-y)))
         (nbands (length bands2)))
    (do ((b (car range) (+ b 1))) ((> b (cdr range)))
      (when (and (>= b 0) (< b nbands))
        (vector-set! bands2 b (logo-sixel-band-copy bands b width))))
    (canvas-plot-turtle-marker-bands bands2 xmin2 xmax2 width height scale
     marker)
    (list bands2 xmin2 xmax2)))
