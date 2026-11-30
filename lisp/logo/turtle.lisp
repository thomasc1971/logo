;; turtle.lisp - Turtle state and motion
;;
;; The turtle is a pure value (an alist). Every operation returns a NEW
;; turtle state; nothing is mutated. That makes the state trivially
;; serializable for the Tapestry Elm model (tui.lisp) and trivially testable.
;;
;; Turtle state:
;;   (:x . X) (:y . Y)                    ; position, Logo coords (y up)
;;   (:heading . DEG)                    ; 0 = north, clockwise positive
;;   (:pen-down . #t/#f)
;;   (:pen-color . (R G B) or nil)
;;   (:pen-size . N)
;;   (:visible . #t/#f)                  ; draw the turtle marker now
;;   (:marker-persistent . #t/#f)        ; keep it across moves (ST, PIL)
;;   (:canvas . CANVAS)                  ; everything drawn so far
;;   (:output . STRINGS)                 ; PRINT/SHOW transcript
;;
;; The turtle marker is an overlay, not part of the canvas: Mikro-Logo's
;; little arrow marks where the turtle stands, and it must not leave a
;; trail behind when the turtle moves (manual §4.2.4, §5.4). PILIND shows
;; it until the next move or turn; ST and Mikro's PIL keep it visible at
;; every pose.
;;
;; Internal file: loaded by logo.lisp into the `logo` package.
(provide 'logo-turtle)

(defun turtle-make (width height)
  "Create a fresh turtle on an empty WIDTH x HEIGHT canvas.
   The marker starts hidden: Mikro-Logo has no arrow until PIL or
   PILIND (manual appendix C), and English ST shows it explicitly."
  (list (cons 'x 0.0)
   (cons 'y 0.0)
   (cons 'heading 0)
   (cons 'pen-down #t)
   (cons 'pen-color nil)
   (cons 'pen-size 1)
   (cons 'visible #f)
   (cons 'marker-persistent #f)
   (cons 'canvas (canvas-make width height))
   (cons 'output nil)))

(defun turtle-x (t) (cdr (assoc 'x t)))

(defun turtle-y (t) (cdr (assoc 'y t)))

(defun turtle-heading (t) (cdr (assoc 'heading t)))

(defun turtle-pen-down? (t) (cdr (assoc 'pen-down t)))

(defun turtle-pen-color (t) (cdr (assoc 'pen-color t)))

(defun turtle-visible? (t) (cdr (assoc 'visible t)))

(defun turtle-marker-persistent? (t)
  (cdr (assoc 'marker-persistent t)))

(defun turtle-marker (t)
  "Return the turtle marker pose (X Y HEADING), or nil when hidden.
   Rendering turns the pose into Mikro-Logo's little open arrow."
  (if (turtle-visible? t)
    (list (turtle-x t) (turtle-y t) (turtle-heading t))
    nil))

(defun turtle-canvas (t) (cdr (assoc 'canvas t)))

(defun turtle-output (t) (cdr (assoc 'output t)))

(defun turtle-with (t key value)
  "Return a copy of turtle T with KEY set to VALUE."
  (let* ((bindings nil))
    (let loop ((rest t))
      (if (null? rest)
        nil
        (let* ((b (car rest)))
          (when (not (eq? (car b) key)) (set! bindings (cons b bindings)))
          (loop (cdr rest)))))
    (cons (cons key value) (reverse bindings))))

(defun turtle-marker-after-motion (t)
  "Hide a one-shot marker after T moves or turns.
   A persistent marker (ST or Mikro PIL) stays visible at the new pose;
   PILIND's arrow is erased by the next movement (manual §4.2.4)."
  (if (turtle-marker-persistent? t) t (turtle-with t 'visible #f)))

(defun turtle-show (t)
  "Show the turtle marker and keep it visible at every pose (ST)."
  (turtle-with (turtle-with t 'marker-persistent #t) 'visible #t))

(defun turtle-hide (t)
  "Hide the turtle marker and stop keeping it visible (HT)."
  (turtle-with (turtle-with t 'marker-persistent #f) 'visible #f))

(defun turtle-show-once (t)
  "Show the marker until the next move or turn (Mikro PILIND)."
  (turtle-with t 'visible #t))

(defun turtle-hide-once (t)
  "Hide a PILIND marker. A persistent PIL marker is unaffected."
  (if (turtle-marker-persistent? t) t (turtle-with t 'visible #f)))

(defun turtle-toggle-marker (t)
  "Toggle the persistent turtle marker (Mikro PIL, manual §5.4)."
  (if (turtle-marker-persistent? t)
    (turtle-hide t)
    (turtle-show t)))

(defun turtle-forward (t dist)
  "Move turtle T forward DIST units. Draws a segment if the pen is down."
  (let* ((rad (logo-deg->rad (turtle-heading t)))
         (nx (+ (turtle-x t) (* dist (sin rad))))
         (ny (+ (turtle-y t) (* dist (cos rad)))))
    (turtle-move-to t nx ny)))

(defun turtle-move-to (t nx ny)
  "Move turtle T to (NX, NY), drawing if the pen is down.
   A zero-distance move draws nothing: it is not a line, and recording a
   zero-length segment would leave a stray dot (Mikro START/HJEM at the
   origin, FD 0, SETX/SETY to the current coordinate)."
  (let* ((x (turtle-x t))
         (y (turtle-y t))
         (t2
          (turtle-marker-after-motion
           (turtle-with (turtle-with t 'x nx) 'y ny))))
    (if (and (turtle-pen-down? t) (not (and (= x nx) (= y ny))))
      (turtle-with t2 'canvas
       (canvas-add-segment (turtle-canvas t) x y nx ny (turtle-pen-color t)))
      t2)))

(defun turtle-turn (t degrees)
  "Turn turtle T by DEGREES (clockwise positive, Logo convention)."
  (turtle-marker-after-motion
   (turtle-with t 'heading
    (logo-normalize-heading (+ (turtle-heading t) degrees)))))

(defun turtle-set-heading (t degrees)
  "Set turtle T heading to DEGREES."
  (turtle-marker-after-motion
   (turtle-with t 'heading (logo-normalize-heading degrees))))

(defun turtle-clear (t)
  "Clear the drawing (CS), keeping position, heading and pen state."
  (turtle-with t 'canvas (canvas-clear (turtle-canvas t))))

(defun turtle-home (t)
  "Move the turtle home (0,0) facing north, drawing if the pen is down."
  (turtle-set-heading (turtle-move-to t 0.0 0.0) 0))

(defun turtle-print (t value)
  "Append VALUE's printed form to the transcript."
  (turtle-with t 'output
   (append (turtle-output t) (list (format nil "~a" value)))))
