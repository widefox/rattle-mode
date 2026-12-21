;;; rattle-mode.el --- Major mode for editing Rattle source code  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Johnathon Weare
;; SPDX-License-Identifier: GPL-2.0-only

;; Author: Johnathon Weare <jrweare@gmail.com>
;; Maintainer: Johnathon Weare <jrweare@gmail.com>
;; Version: 0.1
;; Package-Requires: ((emacs "27.1"))
;; Keywords: languages, rattle
;; URL: https://github.com/widefox/rattle-mode

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, version 2 of the License.
;;
;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Major mode for the Rattle programming language (`.rt' files).
;;
;; Rattle is a Rust-like, dependently-typed systems language whose contracts,
;; ghost items, invariants, assembly bodies, and `prove!' assertions embed
;; AnTT expressions inside `{ ... }' blocks.
;;
;; Features:
;; - Syntax propertization faithful to Rattle's lexer (`scan.rt`, `raw.rt`,
;;   `literal.rt`) and embedded AnTT scanner (`antt_text.rt`):
;;   * Nested `/* ... /* ... */ ... */' block comments and `//' line comments
;;   * Doc comments (`///', `//!', `/** ... */', `/*! ... */')
;;   * Raw strings (`r"..."', `r#"..."#', `br#"..."#', `cr#"..."#')
;;   * Raw identifiers (`r#ident')
;;   * Char and byte-char literals distinguished from lifetimes (`'a', `b'a')
;;   * Embedded AnTT regions (`requires`, `ensures`, `ghost`, `always`,
;;     `canceled`, `panics_only_if`, `total_if`, `spec`, `for "..."`, `prove!')
;;     with AnTT `--' line comments, nested `{- ... -}' block comments,
;;     `«...»' escaped names, primed identifiers (`x''), and AnTT strings.
;; - Font-lock highlighting separated cleanly between Rattle and AnTT regions.
;; - Indentation following Rattle's formatter (`rattle/tools/format`).
;; - `beginning-of-defun' / `end-of-defun' navigation that skips contract
;;   clauses to reach function bodies, plus `imenu' support.

;;; Code:

(require 'cl-lib)
(require 'imenu)
(require 'prog-mode)

;;; Customization

(defgroup rattle nil
  "Major mode for editing Rattle source code."
  :group 'languages
  :prefix "rattle-")

(defcustom rattle-indent-offset 4
  "Number of spaces for each indentation step in `rattle-mode'."
  :type 'integer
  :safe #'integerp
  :group 'rattle)

(defcustom rattle-indent-method-chain t
  "When non-nil, indent chained `.method()' calls by `rattle-indent-offset'."
  :type 'boolean
  :safe #'booleanp
  :group 'rattle)

(defcustom rattle-format-command "rattle_format"
  "Command used to format Rattle source files."
  :type 'string
  :group 'rattle)

;;; Faces

(defface rattle-contract-keyword-face
  '((t :inherit font-lock-preprocessor-face))
  "Face for Rattle contract keywords (`requires', `ensures', `ghost', etc.)."
  :group 'rattle)

(defface rattle-attribute-face
  '((t :inherit font-lock-preprocessor-face))
  "Face for Rattle attributes (`#[...]' and `#![...]')."
  :group 'rattle)

(defface rattle-lifetime-face
  '((t :inherit font-lock-constant-face))
  "Face for Rattle lifetimes and loop labels (`'a', `'static', `'scan')."
  :group 'rattle)

(defface rattle-macro-face
  '((t :inherit font-lock-builtin-face))
  "Face for Rattle macro invocations (`vec!', `assert!', etc.)."
  :group 'rattle)

(defface rattle-doc-comment-face
  '((t :inherit font-lock-doc-face))
  "Face for Rattle documentation comments (`///', `//!', `/**', `/*!')."
  :group 'rattle)

(defface rattle-antt-keyword-face
  '((t :inherit font-lock-keyword-face))
  "Face for AnTT keywords inside embedded contract and ghost blocks."
  :group 'rattle)

(defface rattle-antt-builtin-face
  '((t :inherit font-lock-builtin-face))
  "Face for AnTT builtins and contract vocabulary inside embedded blocks."
  :group 'rattle)

(defface rattle-antt-operator-face
  '((t :inherit font-lock-builtin-face))
  "Face for AnTT Unicode operators inside embedded contract blocks."
  :group 'rattle)

(defface rattle-antt-escaped-name-face
  '((t :inherit font-lock-variable-name-face))
  "Face for AnTT guillemet-escaped identifiers (`«data»')."
  :group 'rattle)

;;; Language Tables

(defconst rattle-keywords
  '("as" "async" "await" "break" "const" "continue" "crate" "do" "dyn"
    "else" "enum" "extern" "final" "fn" "for" "if" "impl" "in" "let"
    "loop" "match" "mod" "move" "mut" "pub" "ref" "return" "self"
    "static" "struct" "super" "trait" "type" "unsafe" "use" "where" "while")
  "Core Rattle keywords (from `rattle/compiler/syntax/src/keyword.rt').")

(defconst rattle-reserved-keywords
  '("abstract" "become" "box" "gen" "macro" "override" "priv" "try"
    "typeof" "unsized" "virtual" "yield")
  "Keywords reserved by Rattle's lexer (`TokenKind::Reserved').")

(defconst rattle-contract-keywords
  '("requires" "ensures" "ghost")
  "Hard Rattle contract keywords (from `keyword.rt').")

(defconst rattle-contextual-clause-keywords
  '("always" "canceled" "panics_only_if" "spec" "total_if")
  "Contextual Rattle contract clause keywords (from `parser/types.rt').")

(defconst rattle-primitive-types
  '("bool" "char" "str"
    "i8" "i16" "i32" "i64" "i128" "isize"
    "u8" "u16" "u32" "u64" "u128" "usize"
    "f32" "f64" "Self")
  "Rattle primitive types and `Self'.")

(defconst rattle-antt-keywords
  '("from" "use" "as" "record" "let" "in" "elim" "unfold" "unfolding"
    "where" "data" "mod" "pub" "abbrev" "axiom" "unfoldable" "ruleset"
    "mutual" "instance" "open" "module" "package")
  "AnTT keywords highlighted inside embedded `{ ... }' contract blocks.")

(defconst rattle-antt-builtins
  '("result" "specs" "types" "args" "io" "this-call" "this-clauses"
    "bounds-end" "bounds-panic" "partial" "total" "total_if"
    "partial_triple" "total_triple" "acquiring" "releasing"
    "limited_to" "panics_only_if" "no_effects" "any_effects" "all_but"
    "Lift" "Unit" "Type" "Bool" "List" "Option" "Result" "Float"
    "true" "false" "Some" "None" "Ok" "Err" "inl" "inr" "pos" "suc"
    "zero" "refl" "absurd" "tt" "cond" "length" "take" "drop"
    "machine_code" "ℕ" "ℤ" "⊤" "⊥")
  "AnTT builtins and contract terms highlighted inside embedded blocks.")

(defconst rattle--non-clause-predecessors
  '("if" "while" "match" "in" "let" "struct" "enum" "trait" "mod" "fn"
    "type" "const" "static" "use" "else" "return" "break" "continue"
    "loop" "for" "where" "as" "ref" "mut" "pub" "unsafe" "extern" "dyn"
    "impl" "do" "finally")
  "Keywords that cannot immediately precede a contextual contract clause.")

;;; Syntax Table

(defvar rattle-mode-syntax-table
  (let ((table (make-syntax-table)))
    ;; Operators and punctuation
    (dolist (ch '(?+ ?- ?= ?& ?| ?! ?% ?^ ?~ ?: ?\; ?, ?. ?@ ?# ?$ ?? ?< ?>))
      (modify-syntax-entry ch "." table))
    ;; Underscore is a symbol constituent
    (modify-syntax-entry ?_ "_" table)
    ;; Double-quoted strings and backslash escape
    (modify-syntax-entry ?\" "\"" table)
    (modify-syntax-entry ?\\ "\\" table)
    ;; Single quote is punctuation by default so lifetimes (`'a') and
    ;; AnTT primed identifiers (`x'') do not open bogus strings; char
    ;; literals are propertized as generic string fences (`|').
    (modify-syntax-entry ?' "." table)
    ;; Comments: `//' line comments and nested `/* ... */' block comments
    (modify-syntax-entry ?/ ". 124b" table)
    (modify-syntax-entry ?* ". 23n" table)
    (modify-syntax-entry ?\n "> b" table)
    (modify-syntax-entry ?\^m "> b" table)
    table)
  "Syntax table for `rattle-mode'.")

;;; Syntax Propertization (Rattle Lexer + Embedded AnTT Scanner)

(defun rattle--word-char-p (ch)
  "Return non-nil if CH is an ASCII Rattle identifier/word character."
  (and ch
       (or (and (>= ch ?a) (<= ch ?z))
           (and (>= ch ?A) (<= ch ?Z))
           (and (>= ch ?0) (<= ch ?9))
           (= ch ?_))))

(defun rattle--word-char-before-p (&optional pos)
  "Return non-nil if the character before POS (default point) is a word char."
  (rattle--word-char-p (char-before (or pos (point)))))

(defun rattle--skip-rattle-block-comment ()
  "Assuming point is right after `/*', skip a nested Rattle block comment."
  (let ((depth 1))
    (while (and (> depth 0) (not (eobp)))
      (cond
       ((and (eq (char-after) ?/) (eq (char-after (1+ (point))) ?*))
        (setq depth (1+ depth))
        (forward-char 2))
       ((and (eq (char-after) ?*) (eq (char-after (1+ (point))) ?/))
        (setq depth (1- depth))
        (forward-char 2))
       (t
        (forward-char 1))))))

(defun rattle--skip-rattle-trivia ()
  "Move point forward past Rattle whitespace and comments."
  (let ((moved t))
    (while moved
      (setq moved nil)
      (when (> (skip-chars-forward " \t\n\r\f") 0)
        (setq moved t))
      (cond
       ((and (eq (char-after) ?/) (eq (char-after (1+ (point))) ?/))
        (end-of-line)
        (setq moved t))
       ((and (eq (char-after) ?/) (eq (char-after (1+ (point))) ?*))
        (forward-char 2)
        (rattle--skip-rattle-block-comment)
        (setq moved t))))))

(defun rattle--skip-rattle-trivia-backward-full ()
  "Move point backward past whitespace, `//' line comments, and `/* */' comments."
  (let ((moved t))
    (while moved
      (setq moved nil)
      (when (< (skip-chars-backward " \t\r\f") 0)
        (setq moved t))
      (cond
       ((and (not (bobp)) (eq (char-before) ?\n))
        (backward-char 1)
        (let ((ppss (syntax-ppss)))
          (when (nth 4 ppss)
            (goto-char (nth 8 ppss))))
        (setq moved t))
       ((and (>= (- (point) (point-min)) 2)
             (eq (char-before) ?/)
             (eq (char-before (1- (point))) ?*))
        (let ((c-ppss (save-excursion (syntax-ppss (1- (point))))))
          (when (nth 4 c-ppss)
            (goto-char (nth 8 c-ppss))
            (setq moved t))))
       (t
        (let ((ppss (syntax-ppss)))
          (when (nth 4 ppss)
            (goto-char (nth 8 ppss))
            (setq moved t))))))))

(defun rattle--preceded-by-dot-or-coloncolon-p (pos)
  "Return non-nil if POS is immediately preceded (modulo trivia) by `.' or `::'."
  (save-excursion
    (goto-char pos)
    (rattle--skip-rattle-trivia-backward-full)
    (or (eq (char-before) ?.)
        (and (eq (char-before) ?:)
             (eq (char-before (1- (point))) ?:)))))

(defun rattle--preceded-by-raw-prefix-p (pos)
  "Return non-nil if POS is immediately preceded by `r#'."
  (and (>= (- pos (point-min)) 2)
       (eq (char-before pos) ?#)
       (eq (char-before (1- pos)) ?r)
       (not (rattle--word-char-before-p (- pos 2)))))

(defun rattle--at-clause-context-p (pos)
  "Return non-nil if a contextual clause keyword at POS is in clause position."
  (save-excursion
    (goto-char pos)
    (rattle--skip-rattle-trivia-backward-full)
    (if (bobp)
        nil
      (let ((ch (char-before)))
        (cond
         ;; Closing delimiters, comma (after `where' predicate), or `|' (closure)
         ((memq ch '(?} ?\) ?> ?\] ?, ?|))
          t)
         ;; `!' only as the never return type `-> !'
         ((eq ch ?!)
          (backward-char 1)
          (rattle--skip-rattle-trivia-backward-full)
          (and (eq (char-before) ?>)
               (eq (char-before (1- (point))) ?-)))
         ;; Preceding word (return type, `logic l', `move', `async', etc.)
         ((rattle--word-char-p ch)
          (let ((end (point)))
            (skip-chars-backward "A-Za-z0-9_")
            (let ((prev (buffer-substring-no-properties (point) end)))
              (not (member prev rattle--non-clause-predecessors)))))
         (t nil))))))

(defun rattle--skip-quoted-string ()
  "Assuming point is on opening `\"', advance past the double-quoted string."
  (forward-char 1)
  (let ((escaped nil)
        (done nil))
    (while (and (not done) (not (eobp)))
      (let ((ch (char-after)))
        (cond
         (escaped
          (setq escaped nil)
          (forward-char 1))
         ((eq ch ?\\)
          (setq escaped t)
          (forward-char 1))
         ((eq ch ?\")
          (forward-char 1)
          (setq done t))
         (t
          (forward-char 1)))))))

(defun rattle--antt-word-ender-p (ch)
  "Return non-nil if CH ends a word in AnTT (matching `antt_text.rt')."
  (or (null ch)
      (memq ch '(?\s ?\t ?\n ?\r ?\( ?\) ?{ ?} ?. ?\; ?, ?@ ?\"
                     ?\u00AB ?\u00BB ?\u2983 ?\u2984))))

(defun rattle--antt-byte-literal-end ()
  "If point starts an AnTT `b'...'' literal, return position after closing `''."
  (when (and (eq (char-after) ?b)
             (eq (char-after (1+ (point))) ?'))
    (let ((c2 (char-after (+ (point) 2)))
          (c3 (char-after (+ (point) 3)))
          (c4 (char-after (+ (point) 4))))
      (cond
       ;; Plain printable ASCII byte (0x20..0x7E except ' and \)
       ((and c2 (>= c2 ?\s) (<= c2 ?~)
             (not (memq c2 '(?' ?\\)))
             (eq c3 ?')
             (rattle--antt-word-ender-p c4))
        (+ (point) 4))
       ;; Escaped byte: \ followed by \, ", ', n, r, t, 0
       ((and (eq c2 ?\\)
             (memq c3 '(?\\ ?\" ?' ?n ?r ?t ?0))
             (eq c4 ?')
             (rattle--antt-word-ender-p (char-after (+ (point) 5))))
        (+ (point) 5))
       (t nil)))))

(defun rattle--propertize-antt-block (open-brace)
  "Propertize an embedded AnTT `{ ... }' block starting at OPEN-BRACE.
Follows `rattle/compiler/syntax/src/antt_text.rt' so AnTT `--' line comments,
nested `{- ... -}' block comments, strings, `b'...'' literals, and `«...»'
escaped names are properly delimited and marked with `rattle-antt-region'."
  (goto-char (1+ open-brace))
  (let ((depth 1)
        (mode 'gap)
        (fence (string-to-syntax "!"))
        (str-fence (string-to-syntax "|"))
        (punct (string-to-syntax "."))
        (sym (string-to-syntax "_")))
    (while (and (> depth 0) (not (eobp)))
      (let ((ch (char-after))
            (next (char-after (1+ (point)))))
        (cond
         ;; AnTT line comment `-- ...' (only in gap mode)
         ((and (eq mode 'gap) (eq ch ?-) (eq next ?-))
          (let ((cstart (point))
                (eol (line-end-position)))
            (put-text-property cstart (1+ cstart) 'syntax-table fence)
            (when (< (1+ cstart) eol)
              (put-text-property (1+ cstart) eol 'syntax-table punct))
            (if (eq (char-after eol) ?\n)
                (progn
                  (put-text-property eol (1+ eol) 'syntax-table fence)
                  (goto-char (1+ eol)))
              (goto-char eol))
            (setq mode 'gap)))

         ;; AnTT byte literal `b'...'' (only in gap mode)
         ((and (eq mode 'gap) (eq ch ?b) (eq next ?')
               (rattle--antt-byte-literal-end))
          (let ((lit-end (rattle--antt-byte-literal-end))
                (open-q (1+ (point))))
            (put-text-property open-q (1+ open-q) 'syntax-table str-fence)
            (when (< (1+ open-q) (1- lit-end))
              (put-text-property (1+ open-q) (1- lit-end) 'syntax-table punct))
            (put-text-property (1- lit-end) lit-end 'syntax-table str-fence)
            (goto-char lit-end)
            (setq mode 'word)))

         ;; AnTT nested block comment `{- ... -}'
         ((and (eq ch ?{) (eq next ?-))
          (let ((cstart (point))
                (bdepth 1))
            (forward-char 2)
            (while (and (> bdepth 0) (not (eobp)))
              (cond
               ((and (eq (char-after) ?{) (eq (char-after (1+ (point))) ?-))
                (setq bdepth (1+ bdepth))
                (forward-char 2))
               ((and (eq (char-after) ?-) (eq (char-after (1+ (point))) ?}))
                (setq bdepth (1- bdepth))
                (forward-char 2))
               (t
                (forward-char 1))))
            (let ((cend (point)))
              (put-text-property cstart (1+ cstart) 'syntax-table fence)
              (if (= bdepth 0)
                  (progn
                    (when (< (1+ cstart) (1- cend))
                      (put-text-property (1+ cstart) (1- cend) 'syntax-table punct))
                    (put-text-property (1- cend) cend 'syntax-table fence))
                (when (< (1+ cstart) cend)
                  (put-text-property (1+ cstart) cend 'syntax-table punct))))
            (setq mode 'gap)))

         ;; AnTT string literal `"..."' (ends at closing quote or newline)
         ((eq ch ?\")
          (forward-char 1)
          (let ((escaped nil)
                (done nil))
            (while (and (not done) (not (eobp)))
              (let ((sc (char-after)))
                (cond
                 ((eq sc ?\n)
                  (setq done t))
                 (escaped
                  (setq escaped nil)
                  (forward-char 1))
                 ((eq sc ?\\)
                  (setq escaped t)
                  (forward-char 1))
                 ((eq sc ?\")
                  (forward-char 1)
                  (setq done t))
                 (t
                  (forward-char 1))))))
          (setq mode 'gap))

         ;; AnTT guillemet-escaped identifier `«...»'
         ((eq ch ?\u00AB)
          (let ((nstart (point)))
            (forward-char 1)
            (while (and (not (eobp))
                        (not (memq (char-after) '(?\u00BB ?\n))))
              (forward-char 1))
            (when (eq (char-after) ?\u00BB)
              (forward-char 1))
            (put-text-property nstart (point) 'syntax-table sym)
            (setq mode 'gap)))

         ;; Nested `{` inside AnTT (e.g., `record { ... }`, `{l}`, `Unit {0}`)
         ((eq ch ?{)
          (setq depth (1+ depth))
          (forward-char 1)
          (setq mode 'gap))

         ;; Closing `}`
         ((eq ch ?})
          (setq depth (1- depth))
          (if (= depth 0)
              (progn
                (when (< (1+ open-brace) (point))
                  (put-text-property (1+ open-brace) (point) 'rattle-antt-region t))
                (forward-char 1))
            (forward-char 1)
            (setq mode 'gap)))

         ;; Neutralize `/' so `//' and `/*' inside AnTT are not Rattle comments
         ((eq ch ?/)
          (put-text-property (point) (1+ (point)) 'syntax-table punct)
          (forward-char 1)
          (setq mode 'word))

         ;; Word-ending characters return to gap mode
         ((memq ch '(?\s ?\t ?\n ?\r ?\( ?\) ?\[ ?\] ?\; ?, ?@ ?\u2983 ?\u2984))
          (forward-char 1)
          (setq mode 'gap))

         ;; Dot (special case `.b'' stays word per `antt_text.rt')
         ((eq ch ?.)
          (setq mode (if (and (eq next ?b) (eq (char-after (+ (point) 2)) ?'))
                         'word
                       'gap))
          (forward-char 1))

         (t
          (forward-char 1)
          (setq mode 'word)))))
    ;; Unclosed AnTT block at EOF: still mark region
    (when (and (> depth 0) (< (1+ open-brace) (point)))
      (put-text-property (1+ open-brace) (point) 'rattle-antt-region t))))

(defun rattle--try-propertize-clause-antt ()
  "If point (after a clause keyword) is followed by `[*] [name] {', scan AnTT.
Returns non-nil if an AnTT block was propertized (advancing point past `}')."
  (let ((saved (point)))
    (rattle--skip-rattle-trivia)
    (when (eq (char-after) ?*)
      (forward-char 1)
      (rattle--skip-rattle-trivia))
    (when (looking-at "[A-Za-z_][A-Za-z0-9_]*")
      (goto-char (match-end 0))
      (rattle--skip-rattle-trivia))
    (if (eq (char-after) ?{)
        (progn
          (rattle--propertize-antt-block (point))
          t)
      (goto-char saved)
      nil)))

(defun rattle--try-propertize-ghost-antt ()
  "If point (after `ghost') opens one or two AnTT blocks, propertize them.
Handles `ghost { ... }', `ghost id: { ... }', `ghost id = { ... }', and
`ghost id: { ... } = { ... }'."
  (let ((saved (point)))
    (rattle--skip-rattle-trivia)
    (cond
     ;; `ghost { from ... use ... };'
     ((eq (char-after) ?{)
      (rattle--propertize-antt-block (point))
      t)
     ;; `ghost name [: { ... }] [= { ... }]'
     ((looking-at "[A-Za-z_][A-Za-z0-9_]*")
      (goto-char (match-end 0))
      (rattle--skip-rattle-trivia)
      (let ((found nil))
        (when (eq (char-after) ?:)
          (forward-char 1)
          (rattle--skip-rattle-trivia)
          (when (eq (char-after) ?{)
            (rattle--propertize-antt-block (point))
            (setq found t)
            (rattle--skip-rattle-trivia)))
        (when (eq (char-after) ?=)
          (forward-char 1)
          (rattle--skip-rattle-trivia)
          (when (eq (char-after) ?{)
            (rattle--propertize-antt-block (point))
            (setq found t)))
        (unless found
          (goto-char saved))
        found))
     (t
      (goto-char saved)
      nil))))

(defun rattle--syntax-propertize-extend-region (start end)
  "Extend `syntax-propertize' region [START, END) to enclose multi-line constructs."
  (let ((new-start start)
        (new-end end))
    ;; If START is inside or adjacent to an AnTT region, back up before its clause
    (when (or (get-text-property new-start 'rattle-antt-region)
              (and (> new-start (point-min))
                   (get-text-property (1- new-start) 'rattle-antt-region)))
      (let ((prev (previous-single-property-change
                   (min (1+ new-start) (point-max)) 'rattle-antt-region)))
        (setq new-start (or prev (point-min)))
        ;; Back up to start of line containing the opening `{` and its clause word
        (save-excursion
          (goto-char new-start)
          (beginning-of-line)
          (when (looking-at "[ \t]*{")
            (forward-line -1))
          ;; Back up across preceding clause lines if needed
          (while (and (> (point) (point-min))
                      (not (looking-at
                            "^[ \t]*\\(?:pub\\|fn\\|async\\|unsafe\\|const\\|asm\\|final\\|safe\\|extern\\|struct\\|enum\\|trait\\|impl\\|ghost\\|requires\\|ensures\\|always\\|canceled\\|panics_only_if\\|total_if\\|spec\\|for\\|prove!\\|let\\)")))
            (forward-line -1))
          (setq new-start (min new-start (line-beginning-position))))))
    ;; Also check syntax-ppss at NEW-START for strings/comments/enclosing AnTT brace
    (let ((ppss (save-excursion (syntax-ppss new-start))))
      (when (nth 8 ppss)
        (save-excursion
          (goto-char (nth 8 ppss))
          (setq new-start (min new-start (line-beginning-position)))))
      (when (and (nth 1 ppss)
                 (< (1+ (nth 1 ppss)) (point-max))
                 (get-text-property (1+ (nth 1 ppss)) 'rattle-antt-region))
        (save-excursion
          (goto-char (nth 1 ppss))
          (beginning-of-line)
          (when (and (looking-at "[ \t]*{") (> (point) (point-min)))
            (forward-line -1))
          (setq new-start (min new-start (line-beginning-position))))))
    ;; If END lands inside an AnTT region, extend past its closing `}`
    (when (and (< new-end (point-max))
               (or (get-text-property new-end 'rattle-antt-region)
                   (and (> new-end (point-min))
                        (get-text-property (1- new-end) 'rattle-antt-region))))
      (let ((next (next-single-property-change new-end 'rattle-antt-region)))
        (setq new-end (min (point-max) (1+ (or next (point-max)))))))
    (when (or (< new-start start) (> new-end end))
      (cons new-start new-end))))

(defun rattle--syntax-propertize (start end)
  "Apply Rattle and embedded AnTT syntax properties between START and END."
  (remove-text-properties start end '(rattle-antt-region nil))
  (let ((str-fence (string-to-syntax "|"))
        (punct (string-to-syntax ".")))
    (save-excursion
      (goto-char start)
      ;; Handle entering inside an already-open Rattle comment or string
      (let ((ppss (syntax-ppss start)))
        (cond
         ((eq (nth 4 ppss) t)
          (end-of-line))
         ((integerp (nth 4 ppss))
          (let ((depth (nth 4 ppss)))
            (while (and (> depth 0) (< (point) end))
              (cond
               ((and (eq (char-after) ?/) (eq (char-after (1+ (point))) ?*))
                (setq depth (1+ depth))
                (forward-char 2))
               ((and (eq (char-after) ?*) (eq (char-after (1+ (point))) ?/))
                (setq depth (1- depth))
                (forward-char 2))
               (t (forward-char 1))))))
         ((nth 3 ppss)
          (let ((delim (nth 3 ppss)))
            (if (eq delim ?\")
                (let ((escaped nil)
                      (done nil))
                  (while (and (not done) (< (point) end))
                    (let ((ch (char-after)))
                      (cond
                       (escaped (setq escaped nil) (forward-char 1))
                       ((eq ch ?\\) (setq escaped t) (forward-char 1))
                       ((eq ch ?\") (forward-char 1) (setq done t))
                       (t (forward-char 1))))))
              (goto-char end))))))
      ;; Main Rattle token scan
      (while (< (point) end)
        (skip-chars-forward " \t\n\r\f" end)
        (when (< (point) end)
          (let ((ch (char-after))
                (next (char-after (1+ (point)))))
            (cond
             ;; Rattle line comment `//'
             ((and (eq ch ?/) (eq next ?/))
              (end-of-line))

             ;; Rattle nested block comment `/* ... */'
             ((and (eq ch ?/) (eq next ?*))
              (forward-char 2)
              (rattle--skip-rattle-block-comment))

             ;; Raw strings: r"...", r#"..."#, br#"..."#, cr#"..."#
             ((and (memq ch '(?r ?b ?c))
                   (not (rattle--word-char-before-p))
                   (looking-at "\\(?:[bc]\\)?r\\(#*\\)\""))
              (let* ((hashes (length (match-string 1)))
                     (open-q (1- (match-end 0)))
                     (closer (concat "\"" (make-string hashes ?#))))
                (goto-char (match-end 0))
                (put-text-property open-q (1+ open-q) 'syntax-table str-fence)
                (if (search-forward closer nil t)
                    (let ((close-q (- (point) hashes 1)))
                      (when (< (1+ open-q) close-q)
                        (put-text-property (1+ open-q) close-q 'syntax-table punct))
                      (put-text-property close-q (1+ close-q) 'syntax-table str-fence))
                  ;; Unclosed raw string
                  (when (< (1+ open-q) (point-max))
                    (put-text-property (1+ open-q) (point-max) 'syntax-table punct))
                  (goto-char (point-max)))))

             ;; Raw identifier `r#ident'
             ((and (eq ch ?r)
                   (eq next ?#)
                   (not (rattle--word-char-before-p))
                   (looking-at "r#[A-Za-z_][A-Za-z0-9_]*"))
              (goto-char (match-end 0)))

             ;; Normal, byte, or C double-quoted string
             ((or (eq ch ?\")
                  (and (memq ch '(?b ?c))
                       (eq next ?\")
                       (not (rattle--word-char-before-p))))
              (when (not (eq ch ?\"))
                (forward-char 1))
              (rattle--skip-quoted-string))

             ;; Char or byte-char literal (`'a'', `'"'', `'\'''`, `'\u{...}'', `b'x'')
             ((and (or (eq ch ?')
                       (and (eq ch ?b)
                            (eq next ?')
                            (not (rattle--word-char-before-p))))
                   (looking-at
                    "\\(?:\\(?1:b\\)\\)?'\\(?:\\\\\\(?:[\\\\'\"nrt0]\\|x[0-9A-Fa-f]\\{2\\}\\|u{[0-9A-Fa-f_]+}\\)\\|[^'\\\\\n\r]\\)'"))
              (let ((open-q (if (match-beginning 1)
                                (1+ (match-beginning 0))
                              (match-beginning 0)))
                    (close-q (1- (match-end 0))))
                (put-text-property open-q (1+ open-q) 'syntax-table str-fence)
                (when (< (1+ open-q) close-q)
                  (put-text-property (1+ open-q) close-q 'syntax-table punct))
                (put-text-property close-q (1+ close-q) 'syntax-table str-fence)
                (goto-char (match-end 0))))

             ;; Lifetime or loop label (`'a', `'static', `'scan:')
             ((and (eq ch ?')
                   (looking-at "'[A-Za-z_][A-Za-z0-9_]*"))
              (goto-char (match-end 0)))

             ;; Identifier or keyword (check for embedded AnTT openers)
             ((and (rattle--word-char-p ch)
                   (looking-at "[A-Za-z_][A-Za-z0-9_]*"))
              (let ((wstart (match-beginning 0))
                    (word (match-string-no-properties 0)))
                (goto-char (match-end 0))
                (cond
                 ;; `prove! { ... }'
                 ((and (string= word "prove")
                       (not (rattle--preceded-by-dot-or-coloncolon-p wstart)))
                  (let ((saved (point)))
                    (rattle--skip-rattle-trivia)
                    (if (eq (char-after) ?!)
                        (progn
                          (forward-char 1)
                          (rattle--skip-rattle-trivia)
                          (if (eq (char-after) ?{)
                              (rattle--propertize-antt-block (point))
                            (goto-char saved)))
                      (goto-char saved))))

                 ;; `ghost { ... }', `ghost x: { ... }', `ghost X = { ... }'
                 ((and (string= word "ghost")
                       (not (rattle--preceded-by-dot-or-coloncolon-p wstart)))
                  (rattle--try-propertize-ghost-antt))

                 ;; `requires [*] [name] { ... }' and `ensures [*] [name] { ... }'
                 ((and (member word '("requires" "ensures"))
                       (not (rattle--preceded-by-dot-or-coloncolon-p wstart)))
                  (rattle--try-propertize-clause-antt))

                 ;; Contextual clauses: `always', `canceled', `panics_only_if',
                 ;; `spec', `total_if'
                 ((and (member word rattle-contextual-clause-keywords)
                       (rattle--at-clause-context-p wstart))
                  (rattle--try-propertize-clause-antt))

                 ;; `asm fn' target clause: `for "x86-64-v3" { ... }'
                 ((and (string= word "for")
                       (not (rattle--preceded-by-dot-or-coloncolon-p wstart)))
                  (let ((saved (point)))
                    (rattle--skip-rattle-trivia)
                    (if (eq (char-after) ?\")
                        (progn
                          (rattle--skip-quoted-string)
                          (rattle--skip-rattle-trivia)
                          (if (eq (char-after) ?{)
                              (rattle--propertize-antt-block (point))
                            (goto-char saved)))
                      (goto-char saved)))))))

             (t
              (forward-char 1)))))))))

;;; Font-Lock

(defun rattle--syntactic-face-function (state)
  "Return face for syntactic element described by `syntax-ppss' STATE."
  (if (nth 3 state)
      'font-lock-string-face
    (let ((start (nth 8 state)))
      (if (get-text-property start 'rattle-antt-region)
          'font-lock-comment-face
        (save-excursion
          (goto-char start)
          (cond
           ;; Line doc comments: `///' (not `////') or `//!'
           ((looking-at "///\\(?:[^/]\\|$\\)\\|//!")
            'rattle-doc-comment-face)
           ;; Block doc comments: `/**' (not `/**/' or `/***') or `/*!'
           ((looking-at "/\\*\\*[^*/]\\|/\\*!")
            'rattle-doc-comment-face)
           (t
            'font-lock-comment-face)))))))

(defun rattle--in-antt-p (pos)
  "Return non-nil if POS is inside an embedded AnTT region."
  (and pos (get-text-property pos 'rattle-antt-region)))

(defun rattle--make-rattle-matcher (regexp &optional check-group)
  "Build a font-lock matcher for REGEXP active only outside AnTT regions.
Also rejects matches preceded by `r#' (raw identifiers).
When CHECK-GROUP is non-nil, check that subexpression start instead of 0."
  (let ((grp (or check-group 0)))
    (lambda (limit)
      (let ((found nil))
        (while (and (not found) (re-search-forward regexp limit t))
          (let ((pos (match-beginning grp)))
            (when (and pos
                       (not (rattle--in-antt-p pos))
                       (not (rattle--preceded-by-raw-prefix-p (match-beginning 0))))
              (setq found t))))
        found))))

(defun rattle--make-antt-matcher (regexp)
  "Build a font-lock matcher for REGEXP active only inside AnTT regions."
  (lambda (limit)
    (let ((found nil))
      (while (and (not found) (re-search-forward regexp limit t))
        (when (rattle--in-antt-p (match-beginning 0))
          (setq found t)))
      found)))

(defun rattle--match-attribute (limit)
  "Font-lock matcher for Rattle attributes `#[...]' and `#![...]' up to LIMIT."
  (let ((found nil))
    (while (and (not found) (re-search-forward "#!?\\[" limit t))
      (let ((attr-start (match-beginning 0))
            (open-bracket (1- (match-end 0))))
        (when (and (not (rattle--in-antt-p attr-start))
                   (not (nth 8 (save-excursion (syntax-ppss attr-start)))))
          (let ((close (ignore-errors (scan-sexps open-bracket 1))))
            (when (and close (<= close limit))
              (set-match-data (list attr-start close))
              (goto-char close)
              (setq found t))))))
    found))

(defconst rattle--contextual-clause-re
  (concat "\\_<\\(" (regexp-opt rattle-contextual-clause-keywords) "\\)\\_>")
  "Regexp matching contextual contract clause words.")

(defun rattle--match-contextual-clause (limit)
  "Font-lock matcher for contextual Rattle contract clauses up to LIMIT."
  (let ((found nil))
    (while (and (not found) (re-search-forward rattle--contextual-clause-re limit t))
      (let ((wstart (match-beginning 1))
            (wend (match-end 1)))
        (when (and (not (rattle--in-antt-p wstart))
                   (not (rattle--preceded-by-raw-prefix-p wstart))
                   (rattle--at-clause-context-p wstart))
          (let ((star-end nil)
                (valid nil))
            (save-excursion
              (goto-char wend)
              (rattle--skip-rattle-trivia)
              (when (eq (char-after) ?*)
                (forward-char 1)
                (setq star-end (point))
                (rattle--skip-rattle-trivia))
              (when (looking-at "[A-Za-z_][A-Za-z0-9_]*")
                (goto-char (match-end 0))
                (rattle--skip-rattle-trivia))
              (when (eq (char-after) ?{)
                (setq valid t)))
            (when valid
              (set-match-data (list wstart (or star-end wend)))
              (goto-char (or star-end wend))
              (setq found t))))))
    found))

(defun rattle--match-level-keyword (limit)
  "Font-lock matcher for contextual `level' keyword in `<level l>' up to LIMIT."
  (let ((found nil))
    (while (and (not found)
                (re-search-forward "\\_<\\(level\\)\\_>[ \t]+[A-Za-z_][A-Za-z0-9_]*" limit t))
      (let ((wstart (match-beginning 1))
            (wend (match-end 1)))
        (when (and (not (rattle--in-antt-p wstart))
                   (not (rattle--preceded-by-raw-prefix-p wstart)))
          (let ((ok (save-excursion
                      (goto-char wstart)
                      (rattle--skip-rattle-trivia-backward-full)
                      (memq (char-before) '(?< ?,)))))
            (when ok
              (set-match-data (list wstart wend wstart wend))
              (goto-char wend)
              (setq found t))))))
    found))

(defun rattle--match-logic-keyword (limit)
  "Font-lock matcher for contextual `logic' keyword in `logic l' up to LIMIT."
  (let ((found nil))
    (while (and (not found)
                (re-search-forward "\\_<\\(logic\\)\\_>[ \t]+[A-Za-z_][A-Za-z0-9_]*" limit t))
      (let ((wstart (match-beginning 1))
            (wend (match-end 1)))
        (when (and (not (rattle--in-antt-p wstart))
                   (not (rattle--preceded-by-raw-prefix-p wstart))
                   (not (rattle--preceded-by-dot-or-coloncolon-p wstart)))
          (let ((ok (save-excursion
                      (goto-char wstart)
                      (rattle--skip-rattle-trivia-backward-full)
                      (let ((ch (char-before)))
                        (or (memq ch '(?\) ?> ?,))
                            (and (rattle--word-char-p ch)
                                 (let ((e (point)))
                                   (skip-chars-backward "A-Za-z0-9_")
                                   (let ((prev (buffer-substring-no-properties (point) e)))
                                     (not (member prev '("let" "fn" "struct" "enum" "trait"
                                                         "mod" "use" "if" "while" "match"
                                                         "in" "return" "break")))))))))))
            (when ok
              (set-match-data (list wstart wend wstart wend))
              (goto-char wend)
              (setq found t))))))
    found))

(defconst rattle-font-lock-keywords
  (list
   ;; --- Rattle regions (outside embedded AnTT) ---
   ;; Attributes `#[...]' and `#![...]' (`keep' preserves string faces inside)
   '(rattle--match-attribute 0 'rattle-attribute-face keep)

   ;; Lifetimes and loop labels (`'a', `'static', `'scan:') — before keywords so
   ;; `'static' is highlighted as a lifetime rather than the `static' keyword.
   (list (rattle--make-rattle-matcher "'[A-Za-z_][A-Za-z0-9_]*")
         0 ''rattle-lifetime-face)

   ;; Hard contract keywords (`requires', `requires*', `ensures', `ensures*', `ghost')
   (list (rattle--make-rattle-matcher "\\_<\\(?:requires\\|ensures\\)\\_>\\*?")
         0 ''rattle-contract-keyword-face)
   (list (rattle--make-rattle-matcher "\\_<ghost\\_>")
         0 ''rattle-contract-keyword-face)
   ;; `prove!' ghost assertion macro
   (list (rattle--make-rattle-matcher "\\_<prove!")
         0 ''rattle-contract-keyword-face)
   ;; Contextual contract clause keywords (`always', `canceled', `panics_only_if',
   ;; `spec', `total_if')
   '(rattle--match-contextual-clause 0 'rattle-contract-keyword-face)

   ;; `macro_rules! name'
   (list (rattle--make-rattle-matcher "\\_<\\(macro_rules!\\)[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)")
         '(1 font-lock-keyword-face)
         '(2 font-lock-function-name-face))
   (list (rattle--make-rattle-matcher "\\_<macro_rules!")
         0 'font-lock-keyword-face)

   ;; Declaration names
   (list (rattle--make-rattle-matcher "\\_<fn\\_>[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)" 1)
         1 'font-lock-function-name-face)
   (list (rattle--make-rattle-matcher
          "\\_<\\(?:struct\\|enum\\|trait\\|type\\)\\_>[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)" 1)
         1 'font-lock-type-face)
   (list (rattle--make-rattle-matcher "\\_<mod\\_>[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)" 1)
         1 'font-lock-constant-face)
   (list (rattle--make-rattle-matcher
          "\\_<\\(?:const\\|static\\)\\_>\\(?:[ \t]+mut\\)?[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)[ \t]*:" 1)
         1 'font-lock-constant-face)
   (list (rattle--make-rattle-matcher
          "\\_<ghost\\_>[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)[ \t]*[:=]" 1)
         1 'font-lock-variable-name-face)

   ;; Core Rattle keywords
   (list (rattle--make-rattle-matcher
          (concat "\\_<" (regexp-opt rattle-keywords t) "\\_>"))
         1 'font-lock-keyword-face)

   ;; Contextual Rattle keywords (`asm fn', `safe fn|static', `finally {', `pin', `level', `logic')
   (list (rattle--make-rattle-matcher "\\_<\\(asm\\)\\_>[ \t]+fn\\_>" 1)
         1 'font-lock-keyword-face)
   (list (rattle--make-rattle-matcher "\\_<\\(safe\\)\\_>[ \t]+\\(?:fn\\|static\\)\\_>" 1)
         1 'font-lock-keyword-face)
   (list (rattle--make-rattle-matcher "\\_<\\(finally\\)\\_>[ \t\n]*{" 1)
         1 'font-lock-keyword-face)
   (list (rattle--make-rattle-matcher
          "\\_<\\(pin\\)\\_>[ \t]+\\(?:mut\\|const\\|self\\|[A-Za-z_][A-Za-z0-9_]*[ \t]*:\\)" 1)
         1 'font-lock-keyword-face)
   '(rattle--match-level-keyword 1 font-lock-keyword-face)
   '(rattle--match-logic-keyword 1 font-lock-keyword-face)

   ;; Macro invocations (`foo!') — after `prove!' and `macro_rules!'
   (list (rattle--make-rattle-matcher "\\_<[A-Za-z_][A-Za-z0-9_]*!")
         0 ''rattle-macro-face)

   ;; Boolean constants
   (list (rattle--make-rattle-matcher "\\_<\\(?:true\\|false\\)\\_>")
         0 'font-lock-constant-face)

   ;; Primitive types and `Self'
   (list (rattle--make-rattle-matcher
          (concat "\\_<" (regexp-opt rattle-primitive-types t) "\\_>"))
         1 'font-lock-type-face)

   ;; ALL_CAPS constants (at least 2 chars, no lowercase)
   (list (rattle--make-rattle-matcher "\\_<[A-Z][A-Z0-9_]+\\_>")
         0 'font-lock-constant-face)

   ;; PascalCase type and variant names
   (list (rattle--make-rattle-matcher "\\_<[A-Z][A-Za-z0-9_]*[a-z][A-Za-z0-9_]*\\_>")
         0 'font-lock-type-face)

   ;; --- Embedded AnTT regions (inside contract/ghost/prove braces) ---
   ;; Escaped identifiers `«data»'
   (list (rattle--make-antt-matcher "«[^»\n]+»")
         0 ''rattle-antt-escaped-name-face)
   ;; AnTT lambda `λ'
   (list (rattle--make-antt-matcher "λ")
         0 ''rattle-antt-keyword-face)
   ;; AnTT keywords
   (list (rattle--make-antt-matcher
          (concat "\\_<" (regexp-opt rattle-antt-keywords t) "\\_>"))
         1 ''rattle-antt-keyword-face)
   ;; AnTT contract builtins and special terms (note hyphenated names like `this-clauses')
   (list (rattle--make-antt-matcher
          (concat "\\(?:^\\|[^A-Za-z0-9_-]\\)\\("
                  (regexp-opt rattle-antt-builtins)
                  "\\)\\(?:$\\|[^A-Za-z0-9_-]\\)"))
         1 ''rattle-antt-builtin-face)
   ;; AnTT Unicode operators
   (list (rattle--make-antt-matcher
          (regexp-opt '("≤ℤ" "<ℤ" "+ℤ" "-ℤ" "*ℤ"
                        "≡" "≢" "→" "↔" "↦" "×" "⊎" "≤" "≥" "∷" "¬" "∙" "◌")))
         0 ''rattle-antt-operator-face))
  "Font-lock keywords for `rattle-mode'.")

;;; Indentation

(defun rattle--line-starts-clause-p ()
  "Return non-nil if the current line (at indentation) starts a contract clause."
  (cond
   ((looking-at "\\(?:requires\\|ensures\\)\\_>")
    t)
   ((looking-at "for[ \t]+\"")
    t)
   ((looking-at (concat "\\(?:" (regexp-opt rattle-contextual-clause-keywords) "\\)\\_>"))
    (and (rattle--at-clause-context-p (point))
         (save-excursion
           (goto-char (match-end 0))
           (rattle--skip-rattle-trivia)
           (when (eq (char-after) ?*)
             (forward-char 1)
             (rattle--skip-rattle-trivia))
           (when (looking-at "[A-Za-z_][A-Za-z0-9_]*")
             (goto-char (match-end 0))
             (rattle--skip-rattle-trivia))
           (eq (char-after) ?{))))
   ((looking-at "logic[ \t]+[A-Za-z_][A-Za-z0-9_]*")
    (rattle--preceded-by-header-or-clause-p))
   ((looking-at "ghost[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]*:[ \t]*{")
    ;; Only a ghost *parameter* clause when following a fn/closure/async header
    ;; or another contract clause, NOT a struct ghost field or trait ghost member.
    (rattle--preceded-by-fn-header-or-clause-p))
   (t nil)))

(defun rattle--line-end-code-pos ()
  "Return position of last non-whitespace, non-comment char on current line."
  (save-excursion
    (end-of-line)
    (let ((bol (line-beginning-position))
          (done nil))
      (while (and (not done) (> (point) bol))
        (let ((ppss (syntax-ppss)))
          (cond
           ((nth 4 ppss)
            (goto-char (max bol (nth 8 ppss))))
           ((memq (char-before) '(?\s ?\t ?\r))
            (skip-chars-backward " \t\r" bol))
           ((and (>= (- (point) bol) 2)
                 (eq (char-before) ?/)
                 (eq (char-before (1- (point))) ?*))
            (let ((cp (save-excursion (syntax-ppss (1- (point))))))
              (if (nth 4 cp)
                  (goto-char (max bol (nth 8 cp)))
                (setq done t))))
           (t
            (setq done t)))))
      (point))))

(defun rattle--line-is-attribute-p ()
  "Return non-nil if current line is a complete attribute `#[...]' or `#![...]'."
  (save-excursion
    (back-to-indentation)
    (when (looking-at "#!?\\[")
      (let ((open-b (1- (match-end 0)))
            (end-pos (rattle--line-end-code-pos)))
        (let ((close (ignore-errors (scan-sexps open-b 1))))
          (and close (= close end-pos)))))))

(defun rattle--prev-code-line-pos (paren-pos)
  "Find position at indentation of previous non-blank, non-comment code line.
Does not step before PAREN-POS (if non-nil).  Returns nil if none exists."
  (save-excursion
    (beginning-of-line)
    (let ((limit (if paren-pos (1+ paren-pos) (point-min)))
          (found nil))
      (while (and (not found) (> (point) limit))
        (forward-line -1)
        (when (>= (point) (save-excursion (goto-char limit) (line-beginning-position)))
          (back-to-indentation)
          (let ((ppss (syntax-ppss)))
            (unless (or (eolp)
                        (nth 4 ppss)
                        (looking-at "//")
                        (and (looking-at "/\\*")
                             (= (point) (rattle--line-end-code-pos))))
              ;; Ensure this line's start or end is at the target paren depth
              ;; (lines like `});' start inside inner parens and close at PAREN-POS).
              (let ((line-pos (point))
                    (end-ppss (save-excursion
                                (syntax-ppss (rattle--line-end-code-pos)))))
                (when (or (equal (nth 1 ppss) paren-pos)
                          (equal (nth 1 end-ppss) paren-pos))
                  (setq found line-pos)))))))
      found)))

(defun rattle--preceded-by-fn-header-or-clause-p ()
  "Return non-nil if current line follows a fn/closure/async header or clause."
  (save-excursion
    (let ((ppss (syntax-ppss (line-beginning-position))))
      (goto-char (line-beginning-position))
      (rattle--skip-rattle-trivia-backward-full)
      (cond
       ((bobp) nil)
       ;; Previous token is closing `}' of an AnTT clause block
       ((and (eq (char-before) ?})
             (> (point) (1+ (point-min)))
             (get-text-property (- (point) 2) 'rattle-antt-region))
        t)
       ;; Previous token is `;', `{', `,' inside struct/impl/trait -> NOT a fn clause
       ((memq (char-before) '(?\; ?{))
        nil)
       ;; Inside `{ ... }', a `,` separates struct fields unless inside a `where' clause
       ((eq (char-before) ?,)
        (rattle--in-where-clause-p (nth 1 ppss)))
       ;; Closing `}' of a non-AnTT block (e.g. previous method body) -> NOT a fn clause
       ((eq (char-before) ?})
        nil)
       (t
        ;; Check whether the preceding statement starts with fn/async/closure/where
        (let ((prev-line (rattle--prev-code-line-pos (nth 1 ppss))))
          (when prev-line
            (goto-char prev-line)
            (or (looking-at
                 "\\(?:pub\\(?:([^)]*)\\)?[ \t]+\\)?\\(?:final[ \t]+\\)?\\(?:const[ \t]+\\)?\\(?:async[ \t]+\\)?\\(?:\\(?:un\\)?safe[ \t]+\\)?\\(?:extern[ \t]+\"[^\"]*\"[ \t]+\\)?\\(?:asm[ \t]+\\)?fn\\_>")
                (looking-at "where\\_>")
                (looking-at "logic\\_>")
                (looking-at ".*\\_<async\\(?:[ \t]+move\\)?[ \t]*$")
                (looking-at ".*|[^|]*|[ \t]*\\(?:->.*\\)?$")
                (eq (char-before (rattle--line-end-code-pos)) ?\))))))))))

(defun rattle--preceded-by-header-or-clause-p ()
  "Return non-nil if current line follows an item/fn header, `where', or clause."
  (save-excursion
    (goto-char (line-beginning-position))
    (rattle--skip-rattle-trivia-backward-full)
    (cond
     ((bobp) nil)
     ((memq (char-before) '(?\; ?{)) nil)
     ((and (eq (char-before) ?})
           (not (and (> (point) (1+ (point-min)))
                     (get-text-property (- (point) 2) 'rattle-antt-region))))
      nil)
     (t t))))

(defun rattle--in-where-clause-p (paren-pos)
  "Return non-nil if current line is inside a `where' clause at PAREN-POS.
If non-nil, returns the indentation of the `where' keyword's line."
  (save-excursion
    (let ((found nil)
          (stopped nil)
          (limit (if paren-pos (1+ paren-pos) (point-min))))
      (beginning-of-line)
      (while (and (not found) (not stopped) (> (point) limit))
        (forward-line -1)
        (back-to-indentation)
        (let ((ppss (syntax-ppss)))
          (when (and (equal (nth 1 ppss) paren-pos)
                     (not (eolp))
                     (not (nth 4 ppss))
                     (not (looking-at "//")))
            (let ((end-pos (rattle--line-end-code-pos)))
              (cond
               ((looking-at "where\\_>")
                (setq found (current-indentation)))
               ;; Stopped by a terminator or an item/clause start
               ((or (memq (char-before end-pos) '(?\; ?{ ?}))
                    (looking-at
                     "\\(?:pub\\|fn\\|struct\\|enum\\|trait\\|impl\\|mod\\|type\\|const\\|static\\|use\\|let\\|#\\|requires\\|ensures\\|always\\|canceled\\|panics_only_if\\|total_if\\|spec\\)\\_>"))
                (setq stopped t)))))))
      found)))

(defun rattle--clause-header-indent (paren-pos)
  "Find the indentation column of the header owning clauses/body at PAREN-POS."
  (save-excursion
    (let ((limit (if paren-pos (save-excursion
                                 (goto-char paren-pos)
                                 (line-beginning-position))
                   (point-min)))
          (fallback (if paren-pos
                        (save-excursion
                          (goto-char paren-pos)
                          (if (eq (char-after paren-pos) ?{)
                              (+ (current-indentation) rattle-indent-offset)
                            (current-indentation)))
                      0))
          (found nil))
      (beginning-of-line)
      (while (and (not found) (> (point) limit))
        (rattle--skip-rattle-trivia-backward-full)
        (when (> (point) limit)
          (cond
           ;; Jump backward over an AnTT `{ ... }' block or parameter list `(...)'
           ((and (eq (char-before) ?})
                 (> (point) (1+ (point-min)))
                 (get-text-property (- (point) 2) 'rattle-antt-region))
            (let ((open (ignore-errors (scan-sexps (point) -1))))
              (if (and open (> open limit))
                  (goto-char open)
                (setq found fallback))))
           ((eq (char-before) ?\))
            (let ((open (ignore-errors (scan-sexps (point) -1))))
              (if (and open (> open limit))
                  (progn
                    (goto-char open)
                    (beginning-of-line)
                    (back-to-indentation)
                    (setq found (current-indentation)))
                (setq found fallback))))
           ((memq (char-before) '(?\; ?{ ?}))
            (setq found fallback))
           (t
            (beginning-of-line)
            (back-to-indentation)
            (cond
             ;; Keep walking past sibling clauses, `where', `logic', and where predicates
             ((or (looking-at "\\(?:requires\\|ensures\\|always\\|canceled\\|panics_only_if\\|total_if\\|spec\\|where\\|logic\\)\\_>")
                  (looking-at "for[ \t]+\"")
                  (looking-at "ghost[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]*:[ \t]*{"))
              nil)
             ;; Found the header line (fn, impl, struct, let, run(async move, etc.)
             ((or (looking-at
                   "\\(?:pub\\(?:([^)]*)\\)?[ \t]+\\)?\\(?:final[ \t]+\\)?\\(?:const[ \t]+\\)?\\(?:async[ \t]+\\)?\\(?:\\(?:un\\)?safe[ \t]+\\)?\\(?:extern[ \t]+\"[^\"]*\"[ \t]+\\)?\\(?:asm[ \t]+\\)?\\(?:fn\\|struct\\|enum\\|trait\\|impl\\|type\\)\\_>")
                  (looking-at "\\(?:let\\|if\\|while\\|for\\|match\\|return\\)\\_>")
                  (<= (point) limit))
              (setq found (current-indentation)))
             ;; Could be a `where' predicate line (e.g. `l >= 1,'); check if inside where
             ((rattle--in-where-clause-p paren-pos)
              nil)
             (t
              (setq found (current-indentation))))))))
      (or found fallback))))

(defun rattle--line-starts-continuation-op-p ()
  "Return non-nil if current line (at indentation) starts with a continuation op."
  (or (looking-at "&&\\|||\\|==\\|!=\\|<=\\|>=\\|->\\|=>\\|+\\|-\\|\\*\\|/[^/*]\\|%\\||[^|]")
      (and (eq (char-after) ?|) (not (looking-at "|[^|]*|")))))

(defun rattle--prev-line-incomplete-p (prev-pos)
  "Return non-nil if the code line at PREV-POS is syntactically incomplete."
  (save-excursion
    (goto-char prev-pos)
    (if (rattle--line-is-attribute-p)
        nil
      (let* ((end-pos (rattle--line-end-code-pos))
             (last-ch (and (> end-pos (line-beginning-position))
                           (char-before end-pos))))
        (cond
         ((null last-ch) nil)
         ;; Terminators that start a fresh item/statement/field on the next line
         ((memq last-ch '(?\; ?{ ?} ?,)) nil)
         ;; `=>' starts an arm body continuation on next line
         ((and (eq last-ch ?>)
               (eq (char-before (1- end-pos)) ?=))
          t)
         ;; Trailing `=` or binary operator or `->`
         ((memq last-ch '(?= ?+ ?- ?* ?/ ?% ?& ?| ?^ ?: ?< ?>))
          t)
         ;; Anything else without `;', `,', `{', `}' (e.g. `let x = expr` before `.iter()`)
         (t t))))))

(defun rattle--calculate-indent ()
  "Calculate the indentation column for the current line, or nil to leave it."
  (save-excursion
    (beginning-of-line)
    (let* ((bol (point))
           (ppss (syntax-ppss bol))
           (paren-pos (nth 1 ppss))
           (in-string (nth 3 ppss))
           (in-comment (nth 4 ppss)))
      (cond
       ;; 1. Inside a multi-line string: do not re-indent
       (in-string nil)

       ;; 2. Inside a multi-line block comment
       (in-comment
        (let* ((c-start (nth 8 ppss))
               (c-col (save-excursion (goto-char c-start) (current-column))))
          (back-to-indentation)
          (cond
           ((get-text-property c-start 'rattle-antt-region)
            c-col)
           ((looking-at "\\*")
            (1+ c-col))
           (t
            (+ c-col 3)))))

       ;; 3. Inside an embedded AnTT region
       ((rattle--in-antt-p bol)
        (back-to-indentation)
        (if paren-pos
            (let ((open-indent (save-excursion
                                 (goto-char paren-pos)
                                 (current-indentation))))
              (if (looking-at "[]})]")
                  open-indent
                (+ open-indent rattle-indent-offset)))
          0))

       ;; 4. Normal Rattle code
       (t
        (back-to-indentation)
        (let ((base-indent
               (if paren-pos
                   (+ (save-excursion (goto-char paren-pos) (current-indentation))
                      rattle-indent-offset)
                 0)))
          (cond
           ;; 4a. Closing delimiter aligns with its opener's line
           ((looking-at "[]})]")
            (if paren-pos
                (save-excursion (goto-char paren-pos) (current-indentation))
              0))

           ;; 4b. `where' aligns with its enclosing declaration
           ((looking-at "where\\_>")
            base-indent)

           ;; 4c. `else' or `finally' on its own line aligns with enclosing statement
           ((looking-at "\\(?:else\\|finally\\)\\_>")
            base-indent)

           ;; 4d. Standalone `{' on its own line after clauses, `where', or header
           ((eq (char-after) ?{)
            (if (rattle--preceded-by-header-or-clause-p)
                (rattle--clause-header-indent paren-pos)
              base-indent))

           ;; 4e. Contract clause or `logic' line
           ((rattle--line-starts-clause-p)
            (+ (rattle--clause-header-indent paren-pos) rattle-indent-offset))

           ;; 4f. Method chain continuation (`.method(...)')
           ((and rattle-indent-method-chain
                 (eq (char-after) ?.)
                 (not (looking-at "\\.\\.")))
            (let ((prev (rattle--prev-code-line-pos paren-pos)))
              (if prev
                  (save-excursion
                    (goto-char prev)
                    (if (eq (char-after) ?.)
                        (current-indentation)
                      (+ (current-indentation) rattle-indent-offset)))
                (+ base-indent rattle-indent-offset))))

           ;; 4g. Inside a `where' clause (predicates)
           ((rattle--in-where-clause-p paren-pos)
            (+ (rattle--in-where-clause-p paren-pos) rattle-indent-offset))

           ;; 4h. Inside `(' or `[' — always block-style at base-indent
           ((and paren-pos (memq (char-after paren-pos) '(?\( ?\[)))
            base-indent)

           ;; 4i. General continuation check inside `{' or at top-level
           (t
            (let ((prev (rattle--prev-code-line-pos paren-pos)))
              (cond
               ((null prev) base-indent)
               ;; Closing `}' of a contract clause block followed by non-`{' code
               ;; shouldn't stay indented at clause depth
               ((and (save-excursion
                       (goto-char prev)
                       (let ((ep (rattle--line-end-code-pos)))
                         (and (eq (char-before ep) ?})
                              (> ep (1+ (point-min)))
                              (get-text-property (- ep 2) 'rattle-antt-region))))
                     (not (rattle--line-starts-clause-p)))
                base-indent)
               ((or (rattle--line-starts-continuation-op-p)
                    (rattle--prev-line-incomplete-p prev))
                (+ base-indent rattle-indent-offset))
               (t base-indent)))))))))))

(defun rattle-indent-line ()
  "Indent the current line as Rattle code."
  (interactive)
  (let ((indent (rattle--calculate-indent)))
    (when indent
      (let ((offset (- (current-column) (current-indentation))))
        (indent-line-to indent)
        (when (> offset 0)
          (forward-char offset))))))

;;; Comment Continuation

(defun rattle--comment-indent-new-line (&optional soft)
  "Break line at point and continue Rattle or AnTT comments.
SOFT is passed to `comment-indent-new-line'."
  (let* ((ppss (syntax-ppss))
         (in-comment (nth 4 ppss))
         (c-start (nth 8 ppss)))
    (if (and in-comment (get-text-property c-start 'rattle-antt-region))
        (let ((is-line-cmt (save-excursion
                             (goto-char c-start)
                             (looking-at "--"))))
          (if is-line-cmt
              (let ((col (save-excursion (goto-char c-start) (current-column))))
                (newline)
                (indent-to col)
                (insert "-- "))
            (comment-indent-new-line soft)))
      (comment-indent-new-line soft))))

;;; Navigation (`beginning-of-defun' / `end-of-defun')

(defconst rattle--defun-regexp
  (concat "^[ \t]*\\(?:pub\\(?:([^)]*)\\)?[ \t]+\\)?"
          "\\(?:final[ \t]+\\)?"
          "\\(?:const[ \t]+\\)?"
          "\\(?:async[ \t]+\\)?"
          "\\(?:\\(?:un\\)?safe[ \t]+\\)?"
          "\\(?:extern[ \t]+\"[^\"]*\"[ \t]+\\)?"
          "\\(?:asm[ \t]+\\)?"
          "\\(?:fn\\|struct\\|enum\\|trait\\|impl\\|mod\\|macro_rules!\\)\\_>")
  "Regexp matching the start of a Rattle item declaration.")

(defun rattle-beginning-of-defun (&optional arg)
  "Move backward to the beginning of a Rattle item/function definition.
With ARG, do it that many times; negative ARG moves forward."
  (interactive "^p")
  (let ((n (or arg 1))
        (found nil))
    (if (< n 0)
        (let ((count (- n)))
          (while (> count 0)
            (end-of-line)
            (let ((hit nil))
              (while (and (not hit) (re-search-forward rattle--defun-regexp nil t))
                (let ((pos (match-beginning 0)))
                  (unless (or (rattle--in-antt-p pos)
                              (nth 8 (save-excursion (syntax-ppss pos))))
                    (goto-char pos)
                    (back-to-indentation)
                    (setq hit t found t)))))
            (setq count (1- count))))
      (while (> n 0)
        (let ((hit nil)
              (start-line (line-beginning-position)))
          (when (= (point) start-line)
            (forward-char -1))
          (while (and (not hit) (re-search-backward rattle--defun-regexp nil t))
            (let ((pos (match-beginning 0)))
              (unless (or (rattle--in-antt-p pos)
                          (nth 8 (save-excursion (syntax-ppss pos))))
                (goto-char pos)
                (back-to-indentation)
                (setq hit t found t)))))
        (setq n (1- n))))
    found))

(defun rattle-end-of-defun ()
  "Move forward to the end of the current Rattle item/function definition.
Skips over `where' clauses and embedded AnTT contract blocks so point lands
after the item's actual body `{ ... }' or terminating `;'."
  (interactive)
  (let ((start (point)))
    (unless (looking-at rattle--defun-regexp)
      (rattle-beginning-of-defun 1))
    ;; Scan forward at the declaration's brace depth until we find the
    ;; non-AnTT body `{ ... }' or a `;' terminating the item.
    (let ((done nil))
      (while (and (not done) (not (eobp)))
        (rattle--skip-rattle-trivia)
        (let ((ch (char-after)))
          (cond
           ((null ch) (setq done t))
           ;; Terminating semicolon (e.g. trait method decl, tuple struct, `mod foo;')
           ((eq ch ?\;)
            (forward-char 1)
            (setq done t))
           ;; Opening brace: skip if it is an embedded AnTT clause block,
           ;; otherwise it is the item body!
           ((eq ch ?{)
            (let ((is-antt (and (< (1+ (point)) (point-max))
                                (rattle--in-antt-p (1+ (point)))))
                  (close (ignore-errors (scan-sexps (point) 1))))
              (if close
                  (progn
                    (goto-char close)
                    (unless is-antt
                      (setq done t)))
                (goto-char (point-max))
                (setq done t))))
           ;; Skip parenthesized/bracketed groups (parameters, attributes, generics)
           ((memq ch '(?\( ?\[))
            (let ((close (ignore-errors (scan-sexps (point) 1))))
              (if close (goto-char close) (forward-char 1))))
           ;; Skip strings
           ((eq ch ?\")
            (let ((close (ignore-errors (scan-sexps (point) 1))))
              (if close (goto-char close) (forward-char 1))))
           (t
            (forward-char 1))))))
    (when (<= (point) start)
      (forward-line 1))))

;;; Imenu

(defvar rattle-imenu-generic-expression
  `(("Functions"
     ,(concat "^[ \t]*\\(?:pub\\(?:([^)]*)\\)?[ \t]+\\)?"
              "\\(?:final[ \t]+\\)?\\(?:const[ \t]+\\)?\\(?:async[ \t]+\\)?"
              "\\(?:\\(?:un\\)?safe[ \t]+\\)?\\(?:extern[ \t]+\"[^\"]*\"[ \t]+\\)?"
              "\\(?:asm[ \t]+\\)?fn[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)")
     1)
    ("Structs"
     "^[ \t]*\\(?:pub\\(?:([^)]*)\\)?[ \t]+\\)?struct[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)"
     1)
    ("Enums"
     "^[ \t]*\\(?:pub\\(?:([^)]*)\\)?[ \t]+\\)?enum[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)"
     1)
    ("Traits"
     "^[ \t]*\\(?:pub\\(?:([^)]*)\\)?[ \t]+\\)?\\(?:unsafe[ \t]+\\)?trait[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)"
     1)
    ("Impls"
     "^[ \t]*\\(?:unsafe[ \t]+\\)?impl\\(?:<[^>]*>\\)?[ \t]+\\([^{;\n]+?\\)[ \t]*\\(?:where\\_>\\|logic\\_>\\|{\\)"
     1)
    ("Types"
     "^[ \t]*\\(?:pub\\(?:([^)]*)\\)?[ \t]+\\)?type[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)"
     1)
    ("Constants"
     "^[ \t]*\\(?:pub\\(?:([^)]*)\\)?[ \t]+\\)?const[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)[ \t]*:"
     1)
    ("Statics"
     "^[ \t]*\\(?:pub\\(?:([^)]*)\\)?[ \t]+\\)?\\(?:safe[ \t]+\\)?static[ \t]+\\(?:mut[ \t]+\\)?\\([A-Za-z_][A-Za-z0-9_]*\\)"
     1)
    ("Modules"
     "^[ \t]*\\(?:pub\\(?:([^)]*)\\)?[ \t]+\\)?mod[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)"
     1)
    ("Macros"
     "^[ \t]*macro_rules![ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)"
     1)
    ("Ghost"
     "^[ \t]*ghost[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)[ \t]*[:=]"
     1))
  "Imenu generic expression for `rattle-mode'.")

;;; Keymap

(defvar rattle-mode-map
  (let ((map (make-sparse-keymap)))
    map)
  "Keymap for `rattle-mode'.")

;;; Major Mode Definition

;;;###autoload
(define-derived-mode rattle-mode prog-mode "Rattle"
  "Major mode for editing Rattle source code (`.rt' files).

\\{rattle-mode-map}"
  :syntax-table rattle-mode-syntax-table
  :group 'rattle

  ;; Comments
  (setq-local comment-start "// ")
  (setq-local comment-end "")
  (setq-local comment-start-skip "\\(?://[/!]?\\|/\\*[*!]?\\|--\\|{-\\)[ \t]*")
  (setq-local comment-end-skip "[ \t]*\\(?:\\s>\\|\\*+/\\|-}\\)")
  (setq-local comment-multi-line t)
  (setq-local comment-line-break-function #'rattle--comment-indent-new-line)

  ;; Syntax propertization (nested comments, raw strings, char literals, AnTT blocks)
  (setq-local parse-sexp-lookup-properties t)
  (setq-local syntax-propertize-function #'rattle--syntax-propertize)
  (add-hook 'syntax-propertize-extend-region-functions
            #'rattle--syntax-propertize-extend-region nil t)

  ;; Font-lock
  (setq-local font-lock-defaults
              '(rattle-font-lock-keywords
                nil nil nil nil
                (font-lock-syntactic-face-function . rattle--syntactic-face-function)))

  ;; Indentation
  (setq-local indent-line-function #'rattle-indent-line)
  (setq-local indent-tabs-mode nil)
  (setq-local electric-indent-chars
              (append '(?\} ?\) ?\]) electric-indent-chars))

  ;; Navigation & Imenu
  (setq-local beginning-of-defun-function #'rattle-beginning-of-defun)
  (setq-local end-of-defun-function #'rattle-end-of-defun)
  (setq-local imenu-generic-expression rattle-imenu-generic-expression)

  ;; Paragraphs (for `fill-paragraph' in comments)
  (setq-local paragraph-start (concat "[ \t]*\\(?://[/!]?[ \t]*\\|\\*[ \t]*\\)?$\\|"
                                      page-delimiter))
  (setq-local paragraph-separate paragraph-start)
  (setq-local adaptive-fill-regexp "[ \t]*\\(?://[/!]?\\|\\*\\|--\\)[ \t]*"))

;;;###autoload
(add-to-list 'auto-mode-alist '("\\.rt\\'" . rattle-mode))

(provide 'rattle-mode)

;;; rattle-mode.el ends here
