;;; rattle-mode-test.el --- ERT tests for rattle-mode  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Johnathon Weare
;; SPDX-License-Identifier: GPL-2.0-only

;; Author: Johnathon Weare <jrweare@gmail.com>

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

;; Comprehensive ERT test suite for `rattle-mode'.

;;; Code:

(require 'ert)
(require 'imenu)
(require 'rattle-mode)

;;; Test Helpers

(defmacro rattle-test--with-buffer (code &rest body)
  "Insert CODE into a temporary `rattle-mode' buffer, fontify it, and run BODY."
  (declare (indent 1) (debug (form body)))
  `(with-temp-buffer
     (insert ,code)
     (rattle-mode)
     (font-lock-ensure)
     (goto-char (point-min))
     ,@body))

(defun rattle-test--face-at-substring (substring &optional occurrence)
  "Return the `face' property at the start of SUBSTRING in current buffer.
OCCURRENCE is a 1-based match count (default 1)."
  (save-excursion
    (let ((case-fold-search nil))
      (goto-char (point-min))
      (let ((count (or occurrence 1)))
        (dotimes (_ count)
          (unless (search-forward substring nil t)
            (ert-fail (format "Substring %S (occurrence %d) not found" substring count)))))
      (get-text-property (match-beginning 0) 'face))))

(defun rattle-test--antt-at-substring (substring &optional occurrence)
  "Return the `rattle-antt-region' property at start of SUBSTRING."
  (save-excursion
    (let ((case-fold-search nil))
      (goto-char (point-min))
      (let ((count (or occurrence 1)))
        (dotimes (_ count)
          (unless (search-forward substring nil t)
            (ert-fail (format "Substring %S (occurrence %d) not found" substring count)))))
      (get-text-property (match-beginning 0) 'rattle-antt-region))))

(defun rattle-test--assert-indent (expected)
  "Strip leading indentation from EXPECTED, indent with `rattle-mode', compare."
  (with-temp-buffer
    (insert expected)
    (rattle-mode)
    (font-lock-ensure)
    ;; Strip leading spaces only on lines outside multi-line strings
    (goto-char (point-min))
    (while (not (eobp))
      (let ((ppss (syntax-ppss (line-beginning-position))))
        (unless (nth 3 ppss)
          (delete-horizontal-space)))
      (forward-line 1))
    (font-lock-ensure)
    (indent-region (point-min) (point-max))
    (should (equal (buffer-string) expected))))

;;; 1. Mode Activation & Defaults

(ert-deftest rattle-test-mode-activation ()
  "Verify `rattle-mode' derivation, defaults, and `auto-mode-alist'."
  (should (eq (cdr (assoc "\\.rt\\'" auto-mode-alist)) 'rattle-mode))
  (rattle-test--with-buffer ""
    (should (derived-mode-p 'prog-mode))
    (should (eq major-mode 'rattle-mode))
    (should (= rattle-indent-offset 4))
    (should (equal comment-start "// "))
    (should parse-sexp-lookup-properties)
    (should (eq syntax-propertize-function #'rattle--syntax-propertize))
    (should (eq indent-line-function #'rattle-indent-line))
    (should (eq beginning-of-defun-function #'rattle-beginning-of-defun))
    (should (eq end-of-defun-function #'rattle-end-of-defun))
    (should imenu-generic-expression)))

;;; 2. Comments (Rattle & Embedded AnTT)

(ert-deftest rattle-test-rattle-comments-and-doc-comments ()
  "Test `//', `///', `//!', `////', `/* */', `/** */', `/*! */', and nesting."
  (rattle-test--with-buffer
      (concat
       "//! Crate doc\n"
       "/// Function doc\n"
       "//// Not a doc comment\n"
       "// Regular line comment\n"
       "/** Block doc */\n"
       "/*! Inner block doc */\n"
       "/**/ /*** not doc */\n"
       "/* outer /* inner \" */ } still outer */\n"
       "fn after_comments() {}\n")
    (should (eq (rattle-test--face-at-substring "Crate doc") 'rattle-doc-comment-face))
    (should (eq (rattle-test--face-at-substring "Function doc") 'rattle-doc-comment-face))
    (should (eq (rattle-test--face-at-substring "Not a doc") 'font-lock-comment-face))
    (should (eq (rattle-test--face-at-substring "Regular line") 'font-lock-comment-face))
    (should (eq (rattle-test--face-at-substring "Block doc") 'rattle-doc-comment-face))
    (should (eq (rattle-test--face-at-substring "Inner block doc") 'rattle-doc-comment-face))
    (should (eq (rattle-test--face-at-substring "not doc") 'font-lock-comment-face))
    (should (eq (rattle-test--face-at-substring "inner") 'font-lock-comment-face))
    (should (eq (rattle-test--face-at-substring "still outer") 'font-lock-comment-face))
    ;; Nested block comment depth checks
    (let ((case-fold-search nil))
      (search-forward "inner")
      (should (= (nth 4 (syntax-ppss)) 2))
      (search-forward "still outer")
      (should (= (nth 4 (syntax-ppss)) 1)))
    ;; Code after nested comment with quote & brace is completely unaffected
    (should (eq (rattle-test--face-at-substring "after_comments") 'font-lock-function-name-face))
    (let ((eof (syntax-ppss (point-max))))
      (should (= (nth 0 eof) 0))
      (should (null (nth 3 eof)))
      (should (null (nth 4 eof))))))

(ert-deftest rattle-test-antt-comments-inside-clauses ()
  "AnTT `--' and nested `{- -}' comments protect braces and ignore `//'/`/*'."
  (rattle-test--with-buffer
      (concat
       "fn antt_comments(x: u8) -> u8\n"
       "    requires {\n"
       "        x < 10 -- unbalanced } in line comment\n"
       "    }\n"
       "    total_if { x' {- outer } {- nested -} still } -} }\n"
       "    ensures { result ≡ x / 2 }\n"
       "{\n"
       "    x / 2\n"
       "}\n")
    (should (eq (rattle-test--face-at-substring "unbalanced") 'font-lock-comment-face))
    (should (eq (rattle-test--face-at-substring "outer") 'font-lock-comment-face))
    (should (eq (rattle-test--face-at-substring "nested") 'font-lock-comment-face))
    (should (eq (rattle-test--face-at-substring "still") 'font-lock-comment-face))
    ;; `x'` inside AnTT is NOT a string/char literal
    (should (null (nth 3 (save-excursion
                           (search-forward "x'")
                           (syntax-ppss)))))
    ;; `ensures` after `total_if` is recognized as Rattle contract keyword
    (should (eq (rattle-test--face-at-substring "ensures") 'rattle-contract-keyword-face))
    (should (null (rattle-test--antt-at-substring "ensures")))
    (should (rattle-test--antt-at-substring "result"))
    ;; Function body is outside AnTT
    (should (null (rattle-test--antt-at-substring "x / 2" 2)))
    (let ((eof (syntax-ppss (point-max))))
      (should (= (nth 0 eof) 0))
      (should (null (nth 3 eof)))
      (should (null (nth 4 eof))))))

(ert-deftest rattle-test-antt-slash-not-rattle-comment ()
  "Verify `//' and `/*' inside AnTT blocks do not open Rattle comments."
  (rattle-test--with-buffer
      (concat
       "fn f() ensures { a // b /* c } {\n"
       "    let y = 1;\n"
       "}\n")
    (should (rattle-test--antt-at-substring "//"))
    (should (null (nth 4 (save-excursion (search-forward "b") (syntax-ppss)))))
    (should (eq (rattle-test--face-at-substring "let") 'font-lock-keyword-face))
    (let ((eof (syntax-ppss (point-max))))
      (should (= (nth 0 eof) 0))
      (should (null (nth 3 eof)))
      (should (null (nth 4 eof))))))

;;; 3. Strings, Raw Strings, Char Literals, and Lifetimes

(ert-deftest rattle-test-strings-raw-strings-and-chars ()
  "Test normal, byte, C, raw strings, char literals, and lifetimes."
  (rattle-test--with-buffer
      (concat
       "fn rank<'a, 'static>(text: &'a str, bytes: &[u8]) -> u8 {\n"
       "    let s1 = \"hello \\\"world\\\"\";\n"
       "    let s2 = b\"bytes\";\n"
       "    let s3 = c\"cstr\";\n"
       "    let r1 = r\"\\\";\n"
       "    let r2 = br#\"\"}\"#;\n"
       "    let r3 = r##\"\"#\"##;\n"
       "    let r4 = cr#\"raw c }\"#;\n"
       "    let c1 = '\"';\n"
       "    let c2 = '\\'';\n"
       "    let c3 = '\\\\';\n"
       "    let c4 = '\\u{1F600}';\n"
       "    let b1 = b'x';\n"
       "    let b2 = b'\\'';\n"
       "    'scan: loop { break 'scan; }\n"
       "    0\n"
       "}\n")
    ;; Strings have string face
    (should (eq (rattle-test--face-at-substring "hello") 'font-lock-string-face))
    (should (eq (rattle-test--face-at-substring "bytes\"") 'font-lock-string-face))
    (should (eq (rattle-test--face-at-substring "cstr") 'font-lock-string-face))
    (should (eq (rattle-test--face-at-substring "raw c }") 'font-lock-string-face))
    ;; Code right after tricky raw strings and char literals stays valid code
    (should (eq (rattle-test--face-at-substring "let r2") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "let r3") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "let r4") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "let c2") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "let c3") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "let c4") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "let b1") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "let b2") 'font-lock-keyword-face))
    ;; Char literals have string face
    (should (eq (rattle-test--face-at-substring "'\"'") 'font-lock-string-face))
    (should (eq (rattle-test--face-at-substring "'\\''") 'font-lock-string-face))
    (should (eq (rattle-test--face-at-substring "'\\\\'") 'font-lock-string-face))
    (should (eq (rattle-test--face-at-substring "'\\u{1F600}'") 'font-lock-string-face))
    ;; Lifetimes and loop labels have lifetime face (NOT string face)
    (should (eq (rattle-test--face-at-substring "'a") 'rattle-lifetime-face))
    (should (eq (rattle-test--face-at-substring "'static") 'rattle-lifetime-face))
    (should (eq (rattle-test--face-at-substring "'scan") 'rattle-lifetime-face))
    ;; Balanced syntax state at EOF
    (let ((eof (syntax-ppss (point-max))))
      (should (= (nth 0 eof) 0))
      (should (null (nth 3 eof)))
      (should (null (nth 4 eof))))))

(ert-deftest rattle-test-b-then-lifetime-not-byte-char ()
  "Verify `b'a' (ident + lifetime, per `scan.rt') is not a byte char literal."
  (rattle-test--with-buffer "fn f() { let _ = b'a; }\n"
    (should (eq (rattle-test--face-at-substring "'a") 'rattle-lifetime-face))
    (should (null (nth 3 (save-excursion (search-forward "'a") (syntax-ppss)))))))

;;; 4. Font-Lock Highlighting (Rattle & AnTT)

(ert-deftest rattle-test-rattle-keywords-and-contextual-keywords ()
  "Test core keywords, contextual keywords, negative cases, and raw idents."
  (rattle-test--with-buffer
      (concat
       "#![targets(\"x86_64-linux\")]\n"
       "#[total]\n"
       "pub asm fn next<level l>(x: u64) -> u64\n"
       "where\n"
       "    l >= 1,\n"
       "    logic l\n"
       "    requires { x < MAX_LIMIT }\n"
       "    ensures { result ≡ x + 1 }\n"
       "    for \"x86-64-v3\" { specs.in_avx2 }\n"
       "{\n"
       "    let pin mut f = async move { 1 };\n"
       "    do { f.await } finally { g() };\n"
       "    if total_if {\n"
       "        let r#requires = 1;\n"
       "        let r#fn = 2;\n"
       "        prove! { r#requires < 10 };\n"
       "    }\n"
       "    vec![1, 2, 3];\n"
       "    x\n"
       "}\n"
       "unsafe extern \"C\" {\n"
       "    pub safe fn abs(x: i32) -> i32;\n"
       "}\n")
    ;; Attributes (with string inside preserving string face)
    (should (eq (rattle-test--face-at-substring "#![targets") 'rattle-attribute-face))
    (should (eq (rattle-test--face-at-substring "\"x86_64-linux\"") 'font-lock-string-face))
    (should (eq (rattle-test--face-at-substring "#[total]") 'rattle-attribute-face))
    ;; Contextual keywords in valid positions
    (should (eq (rattle-test--face-at-substring "asm") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "level") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "logic") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "pin") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "do") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "finally") 'font-lock-keyword-face))
    (should (eq (rattle-test--face-at-substring "safe fn") 'font-lock-keyword-face))
    ;; Contract keywords
    (should (eq (rattle-test--face-at-substring "requires") 'rattle-contract-keyword-face))
    (should (eq (rattle-test--face-at-substring "ensures") 'rattle-contract-keyword-face))
    (should (eq (rattle-test--face-at-substring "prove!") 'rattle-contract-keyword-face))
    ;; Negative case: `if total_if { ... }' is NOT a contract clause or AnTT region
    (should-not (eq (rattle-test--face-at-substring "total_if") 'rattle-contract-keyword-face))
    (should (null (rattle-test--antt-at-substring "let r#requires")))
    ;; Negative case: raw identifiers `r#requires`, `r#fn` are NOT keywords
    (should-not (eq (rattle-test--face-at-substring "requires = 1") 'rattle-contract-keyword-face))
    (should-not (eq (rattle-test--face-at-substring "fn = 2") 'font-lock-keyword-face))
    ;; Macro vs prove!
    (should (eq (rattle-test--face-at-substring "vec!") 'rattle-macro-face))
    ;; Function name, primitive type, ALL_CAPS constant
    (should (eq (rattle-test--face-at-substring "next") 'font-lock-function-name-face))
    (should (eq (rattle-test--face-at-substring "u64") 'font-lock-type-face))
    ;; Embedded AnTT regions
    (should (rattle-test--antt-at-substring "specs.in_avx2"))
    (should (rattle-test--antt-at-substring "result ≡ x + 1"))
    (should (rattle-test--antt-at-substring "r#requires < 10"))))

(ert-deftest rattle-test-all-contract-clauses-and-antt-faces ()
  "Test all contract clause variants and embedded AnTT highlighting."
  (rattle-test--with-buffer
      (concat
       "ghost { from native.List use get_elem? as item_at };\n"
       "pub struct Even {\n"
       "    n: u8,\n"
       "    ghost even: { n % 2 ≡ 0 },\n"
       "}\n"
       "impl Model for Even {\n"
       "    ghost Value = { ℕ };\n"
       "    ghost Even = { λ n. n };\n"
       "}\n"
       "pub trait Score {\n"
       "    ghost value: { Self → ℕ } = { λ _. 0 };\n"
       "}\n"
       "pub unsafe fn full(n: &mut u8) -> u8\n"
       "    ghost limit: { ℕ }\n"
       "    requires* small { n.old < limit }\n"
       "    ensures* { result ≡ n.new × «data» ≢ 0 }\n"
       "    always io { specs.Own (λ calls. length calls ≤ 1) io.log }\n"
       "    canceled { n.new ≡ n.old }\n"
       "    total_if { ⊤ }\n"
       "    panics_only_if { ⊥ }\n"
       "    spec { λ run. limited_to (λ _ _. no_effects) this-clauses run }\n"
       "{\n"
       "    *n\n"
       "}\n")
    ;; Ghost items & fields
    (should (eq (rattle-test--face-at-substring "ghost {") 'rattle-contract-keyword-face))
    (should (eq (rattle-test--face-at-substring "from") 'rattle-antt-keyword-face))
    (should (eq (rattle-test--face-at-substring "use") 'rattle-antt-keyword-face))
    (should (eq (rattle-test--face-at-substring "as") 'rattle-antt-keyword-face))
    (should (rattle-test--antt-at-substring "n % 2"))
    (should (rattle-test--antt-at-substring "ℕ"))
    (should (rattle-test--antt-at-substring "Self → ℕ"))
    (should (rattle-test--antt-at-substring "λ _. 0"))
    ;; All clause keywords
    (should (eq (rattle-test--face-at-substring "requires*") 'rattle-contract-keyword-face))
    (should (eq (rattle-test--face-at-substring "ensures*") 'rattle-contract-keyword-face))
    (should (eq (rattle-test--face-at-substring "always") 'rattle-contract-keyword-face))
    (should (eq (rattle-test--face-at-substring "canceled") 'rattle-contract-keyword-face))
    (should (eq (rattle-test--face-at-substring "total_if") 'rattle-contract-keyword-face))
    (should (eq (rattle-test--face-at-substring "panics_only_if") 'rattle-contract-keyword-face))
    (should (eq (rattle-test--face-at-substring "spec {") 'rattle-contract-keyword-face))
    ;; AnTT faces inside clauses
    (should (eq (rattle-test--face-at-substring "«data»") 'rattle-antt-escaped-name-face))
    (should (eq (rattle-test--face-at-substring "λ") 'rattle-antt-keyword-face))
    (should (eq (rattle-test--face-at-substring "≡") 'rattle-antt-operator-face))
    (should (eq (rattle-test--face-at-substring "≢") 'rattle-antt-operator-face))
    (should (eq (rattle-test--face-at-substring "×") 'rattle-antt-operator-face))
    (should (eq (rattle-test--face-at-substring "≤") 'rattle-antt-operator-face))
    (should (eq (rattle-test--face-at-substring "result") 'rattle-antt-builtin-face))
    (should (eq (rattle-test--face-at-substring "specs") 'rattle-antt-builtin-face))
    (should (eq (rattle-test--face-at-substring "⊤") 'rattle-antt-builtin-face))
    (should (eq (rattle-test--face-at-substring "⊥") 'rattle-antt-builtin-face))
    (should (eq (rattle-test--face-at-substring "limited_to") 'rattle-antt-builtin-face))
    (should (eq (rattle-test--face-at-substring "this-clauses") 'rattle-antt-builtin-face))))

;;; 5. Indentation Tests

(ert-deftest rattle-test-indent-fn-with-contracts ()
  "Test indentation of functions with contracts and multi-line AnTT records."
  (rattle-test--assert-indent
   (concat
    "#[total]\n"
    "pub fn halves(n: u8) -> (u8, u8)\n"
    "    requires small { n < 100 }\n"
    "    ensures sum { result.0 + result.1 ≡ n }\n"
    "    ensures ordered { result.0 ≤ result.1 }\n"
    "{\n"
    "    (n / 2, n - n / 2)\n"
    "}\n")))

(ert-deftest rattle-test-indent-impl-and-multiline-antt ()
  "Test indentation inside `impl' with multi-line `ensures' and nested `record {'."
  (rattle-test--assert-indent
   (concat
    "impl<'src> Lexer<'src> {\n"
    "    pub(crate) fn new(input: Input<'src>) -> Self\n"
    "        requires { length input.text.now ≤ MAX_FILE_BYTES }\n"
    "        ensures {\n"
    "            result ≡ record {\n"
    "                input = input_of input;\n"
    "                read = 0;\n"
    "            }\n"
    "        }\n"
    "    {\n"
    "        Lexer {\n"
    "            input,\n"
    "            previous_end: 0,\n"
    "        }\n"
    "    }\n"
    "}\n")))

(ert-deftest rattle-test-indent-where-levels-and-asm-fn ()
  "Test indentation of `where', `level', `logic', and `asm fn' with `for'."
  (rattle-test--assert-indent
   (concat
    "fn lists<level l, level m>(f: fn<m>(u8))\n"
    "where\n"
    "    l >= max(m, 1) + 1,\n"
    "    logic l\n"
    "{\n"
    "    x.g::<m, _>()\n"
    "}\n"
    "\n"
    "pub asm fn next(x: u64) -> u64\n"
    "    ensures { a }\n"
    "    for \"x86-64-v3\" { code }\n"
    "{\n"
    "    x\n"
    "}\n")))

(ert-deftest rattle-test-indent-closures-async-do-finally ()
  "Test indentation of closures with contracts, `async move', and `do ... finally'."
  (rattle-test--assert-indent
   (concat
    "pub fn in_a_closure() -> u8\n"
    "    ensures { result ≡ 2 }\n"
    "{\n"
    "    let next = |n: u8| -> u8\n"
    "        requires { n < 9 }\n"
    "        ensures { result ≡ n + 1 }\n"
    "    { n + 1 };\n"
    "    run(async move\n"
    "        requires { half + half < 2 ^ 8 }\n"
    "        ensures { result ≡ half + half }\n"
    "    {\n"
    "        nothing().await;\n"
    "        half + half\n"
    "    });\n"
    "    do {\n"
    "        f.await\n"
    "    } finally {\n"
    "        g()\n"
    "    }\n"
    "}\n")))

(ert-deftest rattle-test-indent-struct-ghost-and-model ()
  "Test indentation of structs with `ghost' fields and `impl Model'."
  (rattle-test--assert-indent
   (concat
    "#[derive(Drop)]\n"
    "pub struct Even {\n"
    "    n: u8,\n"
    "    ghost even: { n % 2 ≡ 0 },\n"
    "}\n"
    "\n"
    "impl Model for Even {\n"
    "    ghost Value = { ℕ };\n"
    "    ghost Even = { λ n. n };\n"
    "}\n")))

(ert-deftest rattle-test-indent-method-chains-let-else-match ()
  "Test indentation of method chains, `let ... else', and `match' arms."
  (rattle-test--assert-indent
   (concat
    "fn long_lines<T>(\n"
    "    first_parameter: First,\n"
    "    second_parameter: Second,\n"
    ") -> Option<T>\n"
    "where\n"
    "    T: A + B,\n"
    "{\n"
    "    let Some(value) = collection\n"
    "        .iter()\n"
    "        .filter(|element| element.is_wanted())\n"
    "        .next()\n"
    "    else {\n"
    "        return None\n"
    "    };\n"
    "    match value {\n"
    "        Some(v) => {\n"
    "            compute(v)\n"
    "        }\n"
    "        None => 0,\n"
    "    }\n"
    "}\n")))

(ert-deftest rattle-test-indent-preserves-multiline-strings ()
  "Multi-line raw strings must keep their interior indentation untouched."
  (rattle-test--assert-indent
   (concat
    "fn raw_multiline() -> &'static str {\n"
    "    r#\"\n"
    "  keep two spaces\n"
    "        keep eight spaces\n"
    "\"#\n"
    "}\n")))

(ert-deftest rattle-test-indent-tricky-antt-cases ()
  "Test indentation of the tricky `cases.rt' AnTT + Rattle snippet."
  (rattle-test--assert-indent
   (concat
    "fn antt_text()\n"
    "    requires {\n"
    "        a, b \"}\" -- }\n"
    "    }\n"
    "    total_if { x' {- } -} }\n"
    "    ensures* owns {\n"
    "        a\n"
    "        b\n"
    "    }\n"
    "{\n"
    "    if total_if {\n"
    "        a;\n"
    "        b\n"
    "    }\n"
    "    prove! { a; b };\n"
    "    let f = |x|\n"
    "        ensures { a; b }\n"
    "    { x };\n"
    "}\n")))

;;; 6. Navigation, Imenu, and Live Re-Propertization

(ert-deftest rattle-test-defun-navigation-skips-contracts ()
  "Verify `end-of-defun' skips `requires'/`ensures' blocks to the function body."
  (rattle-test--with-buffer
      (concat
       "pub fn first(x: u8) -> u8\n"
       "    requires { x < 10 }\n"
       "    ensures { result ≡ x + 1 }\n"
       "{\n"
       "    x + 1\n"
       "}\n"
       "\n"
       "pub asm fn second(x: u64) -> u64\n"
       "    for \"x86-64-v3\" { specs.code }\n"
       "{\n"
       "    x\n"
       "}\n")
    (goto-char (point-min))
    (end-of-defun)
    ;; Must have skipped past `requires`, `ensures`, AND the body `{ x + 1 }`
    (should (> (point) (save-excursion (goto-char (point-min))
                                       (search-forward "x + 1"))))
    (should (< (point) (save-excursion (goto-char (point-min))
                                       (search-forward "pub asm fn second"))))
    ;; Now test `beginning-of-defun' from inside `second`'s body
    (search-forward "x\n")
    (beginning-of-defun)
    (should (looking-at "pub asm fn second"))))

(ert-deftest rattle-test-forward-sexp-over-tricky-antt-brace ()
  "Verify `forward-sexp' matches `{ ... }' containing `\"}\"', `-- }', `{- } -}', `x''."
  (rattle-test--with-buffer
      "fn f() requires { \"}\" -- }\n {- } -} x' } { 1 }\n"
    (search-forward "requires ")
    (let ((open (point)))
      (forward-sexp 1)
      (should (equal (buffer-substring-no-properties open (point))
                     "{ \"}\" -- }\n {- } -} x' }")))))

(ert-deftest rattle-test-imenu-extraction ()
  "Verify `imenu' extracts Rattle functions, types, impls, macros, and ghost items."
  (rattle-test--with-buffer
      (concat
       "mod inner {}\n"
       "const LIMIT: usize = 10;\n"
       "pub struct Even { n: u8 }\n"
       "pub enum Color { Red }\n"
       "pub trait Score {\n"
       "    ghost value: { Self → ℕ };\n"
       "}\n"
       "impl Score for Even {}\n"
       "pub type Alias = u8;\n"
       "macro_rules! pair { () => {}; }\n"
       "pub asm fn fast(x: u64) -> u64 { x }\n"
       "pub async fn fetch() {}\n")
    (let ((index (funcall imenu-create-index-function)))
      (should (assoc "fast" (cdr (assoc "Functions" index))))
      (should (assoc "fetch" (cdr (assoc "Functions" index))))
      (should (assoc "Even" (cdr (assoc "Structs" index))))
      (should (assoc "Color" (cdr (assoc "Enums" index))))
      (should (assoc "Score" (cdr (assoc "Traits" index))))
      (should (assoc "Score for Even" (cdr (assoc "Impls" index))))
      (should (assoc "Alias" (cdr (assoc "Types" index))))
      (should (assoc "LIMIT" (cdr (assoc "Constants" index))))
      (should (assoc "inner" (cdr (assoc "Modules" index))))
      (should (assoc "pair" (cdr (assoc "Macros" index))))
      (should (assoc "value" (cdr (assoc "Ghost" index)))))))

(ert-deftest rattle-test-live-edit-repropertize-antt ()
  "Editing inside a `requires { ... }' block re-propertizes cleanly."
  (rattle-test--with-buffer
      (concat
       "fn f(x: u8) -> u8\n"
       "    requires {\n"
       "        x < 10\n"
       "    }\n"
       "{\n"
       "    let y = x;\n"
       "    y\n"
       "}\n")
    (search-forward "x < 10")
    (insert " -- }")
    (syntax-propertize (point-max))
    (font-lock-ensure)
    (should (eq (rattle-test--face-at-substring "--") 'font-lock-comment-delimiter-face))
    (should (eq (rattle-test--face-at-substring "}
    }") 'font-lock-comment-face))
    (should (eq (rattle-test--face-at-substring "let y") 'font-lock-keyword-face))
    (should (null (rattle-test--antt-at-substring "let y")))
    (let ((eof (syntax-ppss (point-max))))
      (should (= (nth 0 eof) 0))
      (should (null (nth 3 eof)))
      (should (null (nth 4 eof))))))

(ert-deftest rattle-test-attributes-and-fns-inside-strings-no-hang ()
  "Attributes and `fn' inside strings/comments must not hang font-lock or nav."
  (rattle-test--with-buffer
      (concat
       "const S: &str = \"\\\n"
       "#[derive(Drop)]\n"
       "fn fake() {}\n"
       "\";\n"
       "fn real() {}\n")
    (should (eq (rattle-test--face-at-substring "#[derive") 'font-lock-string-face))
    (should (eq (rattle-test--face-at-substring "real") 'font-lock-function-name-face))
    (goto-char (point-min))
    (rattle-beginning-of-defun -1)
    (should (looking-at "fn real"))))

(provide 'rattle-mode-test)

;;; rattle-mode-test.el ends here
