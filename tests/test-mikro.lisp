;; test-mikro.lisp - Mikro-Logo dialect front end and procedure compiler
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

(defun run-mikro (source)
  (logo-run source 200 200 'mikro))

(defun run-mikro-line (source)
  (logo-run source 200 200 'mikro 'command-line))

(defun marker-int (t)
  "Return the turtle marker pose with floored coordinates, or nil."
  (let ((marker (turtle-marker t)))
    (if (null? marker) nil (map floor marker))))

;; ---------------------------------------------------------------------------
;; Tokenizer and parser
;; ---------------------------------------------------------------------------
(assert-equal
 '((:word "FREM") (:num 10) (:semicolon) (:word "VENSTRE") (:num 90))
 (logo-mikro-tokenize "frem 10; venstre 90")
 "tokenizer keeps line and command boundaries")
(assert-equal "LÆR" (logo-upcase "lær")
 "Danish upcasing folds æ, ø and å")
(assert-equal '((:word "LÆR")) (logo-mikro-tokenize "lær")
 "tokenizer uppercases Danish command words")
(assert-equal '((:word "HJØRNE")) (logo-mikro-tokenize "hjørne")
 "tokenizer accepts Danish letters in names")
(assert-equal
 '((cmd "FD" 10) (cmd "LT" 90) (cmd "FD" 10))
 (logo-mikro-parse "frem 10; venstre 90; frem 10" 'command-line)
 "command line parses semicolon-separated statements")
(assert-equal
 '((cmd "FD" (:call "QUOTIENT" (360 (:mikro-var "ANTAL")))))
 (logo-mikro-parse "frem 360/antal" 'command-line)
 "infix division")
(assert-equal
 '((cmd "FD" (:call "SUM" ((:list ((:mikro-var "SIDE") 2))))))
 (logo-mikro-parse "frem side+2" 'command-line)
 "infix addition")
(assert-equal
 '((cmd "FD" (:call "MIKRO-POW" (2 10))))
 (logo-mikro-parse "frem 2^10" 'command-line)
 "infix power")
(assert-equal
 '((cmd "FD" (:call "MIKRO-POW" (2 (:call "MIKRO-POW" (3 2))))))
 (logo-mikro-parse "frem 2^3^2" 'command-line)
 "power is right-associative")
(assert-equal
 '((cmd "FD" (:call "PRODUCT" ((:list (2 (:call "SUM" ((:list (3 4))))))))))
 (logo-mikro-parse "frem 2*(3+4)" 'command-line)
 "parentheses and precedence")
(assert-equal
 '((:word "SÆTXY") (:sign "-") (:num 40) (:sign "-") (:num 40))
 (logo-mikro-tokenize "sætxy -40 -40")
 "a blank-led glued sign is a sign token (manual §4.1)")
(assert-equal
 '((cmd "MIKRO-SETXY" (:call "MIKRO-NEG" (40)) (:call "MIKRO-NEG" (40))))
 (logo-mikro-parse "sætxy -40 -40" 'command-line)
 "both SÆTXY arguments may be negative")

(define startop-args
  (car (logo-mikro-parse "sætxy -antal*side*3/4 -140" 'command-line)))

(assert-equal 4 (length startop-args)
 "the manual's B.4 SÆTXY line parses as two arguments")
(assert-equal '(:call "MIKRO-NEG" (140)) (cadddr startop-args)
 "the second B.4 argument keeps its leading sign")
(assert-equal
 '((cmd "FD" (:call "DIFFERENCE" (10 2))))
 (logo-mikro-parse "frem 10 - 2" 'command-line)
 "spaced binary minus still parses (deliberate relaxation)")

(assert-true (error? (logo-mikro-parse "frem 10 -2" 'command-line))
 "a blank-led glued sign ends the expression instead of subtracting")

(assert-equal
 '((make (:word "X") (:call "SUM" ((:list ((:mikro-var "X") 1))))))
 (logo-mikro-parse "x:=x+1" 'command-line)
 "assignment with :=")
(assert-equal
 '((make (:word "X") 4))
 (logo-mikro-parse "x = 4" 'command-line)
 "assignment with =")
(assert-equal
 '((if (:call "MIKRO-NOT-ZERO" ((:call "MIKRO-LT" ((:mikro-var "X") 10))))
     ((cmd "FD" 10))))
 (logo-mikro-parse "hvis x<10; frem 10; sluthvis" 'command-line)
 "single-line HVIS")
(assert-equal '((cmd "PILIND")) (logo-mikro-parse "pilind" 'command-line)
 "PILIND parses as a sentence")
(assert-equal '((cmd "PILUD")) (logo-mikro-parse "pilud" 'command-line)
 "PILUD parses as a sentence")
(assert-equal '((cmd "MIKRO-PIL")) (logo-mikro-parse "pil" 'command-line)
 "PIL parses on the command line")

(assert-true (error? (logo-mikro-parse "pil" 'procedure))
 "PIL is rejected inside a procedure")

;; ---------------------------------------------------------------------------
;; Interpreter
;; ---------------------------------------------------------------------------
(define polygon
  "begynd polygon side antal
   gentag antal
      frem side
      venstre 360/antal
   hertil
slut
polygon 20 8
")

(define polygon-state (run-mikro polygon))

(assert-true (not (error? polygon-state)) "polygon procedure runs")

(assert-equal 8
 (length
  (canvas-segments (turtle-canvas (logo-interp-turtle polygon-state))))
 "polygon 20 8 draws eight sides")

(define recursive
  "begynd spiral side vinkel
   hvis side>40
      stop
   ellers
      frem side
      venstre vinkel
      spiral side+2 vinkel
   sluthvis
slut
spiral 2 90
")

(define recursive-state (run-mikro recursive))

(assert-true (not (error? recursive-state)) "hvis/ellers/sluthvis and stop run")

(assert-equal 20
 (length
  (canvas-segments (turtle-canvas (logo-interp-turtle recursive-state))))
 "spiral stops after the condition becomes true")

(define repeat-line (run-mikro-line "gentag 4; frem 10; venstre 90; hertil\n"))

(assert-equal 4
 (length (canvas-segments (turtle-canvas (logo-interp-turtle repeat-line))))
 "single-line GENTAG executes")

(define ifelse-line
  (run-mikro-line "hvis 0; frem 10; ellers; frem 20; sluthvis\n"))

(assert-equal 1
 (length (canvas-segments (turtle-canvas (logo-interp-turtle ifelse-line))))
 "single-line HVIS/ELLERS executes the false branch")
(assert-equal 20.0 (turtle-y (logo-interp-turtle ifelse-line))
 "the else branch ran")

(define compare-state (run-mikro "skriv 9*9=81\nskriv 1<2\n"))

(assert-equal '("1" "1")
 (turtle-output (logo-interp-turtle compare-state))
 "relational operators produce numeric truth values")

(define default-state (run-mikro "skriv uinitialiseret+1\n"))

(assert-equal '("1") (turtle-output (logo-interp-turtle default-state))
 "unbound Mikro variables read as 0")

(define zero-state
  (run-mikro "begynd t x\nhvis x\nfrem 10\nsluthvis\nslut\nt 0\nt 1\n"))

(assert-equal 1
 (length (canvas-segments (turtle-canvas (logo-interp-turtle zero-state))))
 "zero is false and non-zero is true")

(define assignment-state (run-mikro "x:=5\nskriv x+2\n"))

(assert-equal '("7") (turtle-output (logo-interp-turtle assignment-state))
 "assignment and expression evaluation")

(define hvor-state
  (run-mikro "frem 10\nhvor x y h\nskriv x\nskriv y\nskriv h\n"))

(assert-equal '("0" "10" "0") (turtle-output (logo-interp-turtle hvor-state))
 "HVOR assigns x, y and heading")

(define setxy-negative (run-mikro-line "sætxy -40 -40\n"))

(assert-equal '(-40 -40)
 (list (turtle-x (logo-interp-turtle setxy-negative))
  (turtle-y (logo-interp-turtle setxy-negative)))
 "SÆTXY moves to two negative coordinates")

;; START homes the turtle; homing from the origin is not a line, so it
;; must not leave a dot at the centre of the canvas.
(define start-alone (run-mikro "start\n"))

(assert-equal 0
 (length (canvas-segments (turtle-canvas (logo-interp-turtle start-alone))))
 "START at the origin draws no stray dot")

;; Manual §4.2.4: START is HJEM followed by VISKUD, not the other way
;; round, so the move home is cleared and leaves no line.
(define started-away (logo-interp-turtle (run-mikro "sætxy 50 0\nstart\n")))

(assert-equal 0 (length (canvas-segments (turtle-canvas started-away)))
 "START clears the move home")
(assert-equal '(0.0 0.0)
 (list (turtle-x started-away) (turtle-y started-away))
 "START homes the turtle")

;; Turtle marker sentences (manual §4.2.4). PIL itself is a command
;; (manual §5.4): it parses on the command line and the TUI handles it.
(define pil-state
  (logo-interp-turtle (run-mikro-line "pil\nfrem 10\nvenstre 90\n")))

(assert-equal '(0 10 270) (marker-int pil-state)
 "PIL marks the turtle at its new pose after a move and turn")
(assert-equal #t (turtle-marker-persistent? pil-state)
 "PIL keeps the marker after movement")

(define pilind-state (run-mikro "pilind\n"))

(assert-equal '(0 0 0) (marker-int (logo-interp-turtle pilind-state))
 "PILIND shows the marker at the current pose")
(assert-equal nil
 (marker-int (logo-interp-turtle (run-mikro "pilind\nfrem 10\n")))
 "a PILIND marker is erased by a move")
(assert-equal nil
 (marker-int (logo-interp-turtle (run-mikro "pilind\nvenstre 90\n")))
 "a PILIND marker is erased by a turn")
(assert-equal '(0 0 0)
 (marker-int (logo-interp-turtle (run-mikro "pilind\nviskud\n")))
 "VISKUD keeps the PILIND marker, which only motion erases")
(assert-equal nil
 (marker-int (logo-interp-turtle (run-mikro "pilind\npilud\n")))
 "PILUD hides a PILIND marker")
(assert-equal nil
 (marker-int (logo-interp-turtle (run-mikro "pilind\nstart\n")))
 "START erases a PILIND marker")
(assert-equal '(0 10 0)
 (marker-int
  (logo-interp-turtle (run-mikro-line "pil\npilud\nfrem 10\n")))
 "PILUD leaves a persistent PIL marker alone")
(assert-equal nil
 (marker-int (logo-interp-turtle (run-mikro-line "pil\npil\n")))
 "PIL toggles the marker off")
(assert-equal '(0 0 0)
 (marker-int
  (logo-interp-turtle (run-mikro-line "pil\nfrem 10\nstart\n")))
 "PIL keeps the marker through START")

;; ---------------------------------------------------------------------------
;; Procedure compiler
;; ---------------------------------------------------------------------------
(define compiled
  (logo-mikro-compile-lines
   (list "begynd polygon side antal" "gentag antal" "frem side"
    "venstre 360/antal" "hertil")))

(assert-equal 'ok (car compiled) "compiler succeeds")
(assert-equal "POLYGON" (cadr compiled) "compiler returns the name")
(assert-equal '("SIDE" "ANTAL") (caddr compiled) "compiler returns parameters")
(assert-equal
 '("begynd polygon side antal" "   gentag antal" "      frem side"
   "      venstre 360/antal" "   hertil" "slut")
 (list-ref compiled 4)
 "compiler auto-inserts SLUT and indents three spaces per level")

(define no-slut (logo-mikro-compile-lines (list "begynd x" "frem 1")))

(assert-equal 'ok (car no-slut) "compiler accepts a body without SLUT")

(define danish
  (logo-mikro-compile-lines (list "begynd hjørne side" "frem side" "slut")))

(assert-equal 'ok (car danish) "compiler accepts a Danish procedure name")
(assert-equal "HJØRNE" (cadr danish)
 "compiler folds æ, ø and å in procedure names")

(define too-long
  (logo-mikro-compile-lines
   (cons "begynd x"
    (append
     (let loop ((n 0)
                (out nil))
       (if (= n 20) (reverse out) (loop (+ n 1) (cons "frem 1" out))))
     (list "slut")))))

(assert-equal 'error (car too-long) "compiler rejects more than 21 lines")
(assert-equal "For mange linier" (cadr too-long) "line-limit message")

(define too-many-params
  (logo-mikro-compile-lines (list "begynd x a b c d e f g" "slut")))

(assert-equal "Højst 6 parametre i x : begynd x a b c d e f g"
 (cadr too-many-params)
 "parameter-limit message uses the original's procedure/line context")

(define bad-header (logo-mikro-compile-lines (list "to x" "frem 1" "slut")))

(assert-equal "Fejl i begynd" (cadr bad-header) "header error message")

(define two-statements
  (logo-mikro-compile-lines (list "begynd x" "frem 1 venstre 90" "slut")))

(assert-equal 'error (car two-statements)
 "compiler rejects two statements on one line")

(define known (make-hash-table))

(hash-set! known "POLYGON" 2)

(define calls-known
  (logo-mikro-compile-lines
   (list "begynd hus side" "polygon side 4" "slut") known))

(assert-equal 'ok (car calls-known)
 "compiler accepts calls to already-defined procedures")

;; The RC759 A4 compiler stops at the first top-level SLUT and ignores
;; everything after it. See docs/PROBING.md for the original-binary probe.
(define first-procedure-only
  (logo-mikro-compile-lines
   (list "begynd x" "frem 1" "slut" "begynd y" "frem 2" "slut"
    "start" "frem 99")))

(assert-equal 'ok (car first-procedure-only)
 "compiler ignores a second procedure after the first SLUT")
(assert-equal "X" (cadr first-procedure-only)
 "compiler keeps the first procedure's name")
(assert-equal
 '("begynd x" "   frem 1" "slut") (list-ref first-procedure-only 4)
 "only the first procedure is canonicalised and stored")

(define fibonacci-page
  (logo-mikro-compile-lines
   (list "begynd bue radius" "   gentag 9" "      frem 11*radius/63"
    "      højre 10" "   hertil" "slut" "" "begynd fibspiral a b antal"
    "   hvis antal>0" "      bue a" "      fibspiral b a+b antal-1"
    "   sluthvis" "slut" "" "start" "løft" "sætxy -35 -29" "tegn"
    "fibspiral 2 2 10" "løft")))

(assert-equal 'ok (car fibonacci-page)
 "the Fibonacci page compiles without an editor error")
(assert-equal "BUE" (cadr fibonacci-page)
 "the Fibonacci page compiles BUE as its only procedure")

(assert-true
 (not (string-contains? (join (list-ref fibonacci-page 4) "\n") "FIBSPIRAL"))
 "the ignored second procedure is not part of BUE's canonical source")

;; Trailing lines are outside the first procedure, so they do not count
;; against its 21-line limit.
(define trailing-lines
  (logo-mikro-compile-lines
   (append (list "begynd x" "slut")
    (let loop ((n 0)
               (out nil))
      (if (= n 30) (reverse out) (loop (+ n 1) (cons "frem 1" out)))))))

(assert-equal 'ok (car trailing-lines)
 "trailing lines after the first SLUT do not make the procedure too long")

;; Translation errors name the procedure and the offending line, as the
;; original RC759 editor does (manual E.2.1).
(define unclosed-loop
  (logo-mikro-compile-lines (list "begynd z" "gentag 2" "slut")))

(assert-equal "Fejl i løkke i z : slut" (cadr unclosed-loop)
 "unclosed loop reports the procedure and SLUT line")

(define missing-arg (logo-mikro-compile-lines (list "begynd q" "frem" "slut")))

(assert-equal "Navn eller tal mangler i q : frem" (cadr missing-arg)
 "missing argument reports the procedure and offending line")

(define extra-expression
  (logo-mikro-compile-lines (list "begynd q" "frem 1 venstre 90" "slut")))

(assert-equal "Mere end eet udtryk: VENSTRE i q : frem 1 venstre 90"
 (cadr extra-expression)
 "extra expression reports the procedure and offending line")

;; Command-line errors stay bare; the procedure context is editor-only.
(define command-missing (logo-mikro-parse "frem" 'command-line))

(assert-equal "Navn eller tal mangler" (error-message command-missing)
 "command-line errors do not get editor context")

;; Command-line definitions are forbidden.
(define command-def (logo-mikro-parse "begynd x\nfrem 1\nslut" 'command-line))

(assert-true (error? command-def) "BEGYND is rejected at the command line")

(assert-equal "sætning/begynd/slut er ikke tilladt"
 (error-message command-def) "command-line definition message")

(format #t "~%Passed: ~a, Failed: ~a~%" passed failed)

(if (> failed 0) (exit 1) (exit 0))
