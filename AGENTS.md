<!-- Copyright (C) 2026 Johnathon Weare -->
<!-- Author: Johnathon Weare <jrweare@gmail.com> -->
<!-- SPDX-License-Identifier: GPL-2.0-only -->

# Working with this repository

This repository (<https://github.com/widefox/rattle-mode>) provides `rattle-mode`, a pure Emacs Lisp major mode for the Rattle programming language (`.rt` files). Rattle is a Rust-like, dependently-typed systems language whose contracts, `ghost` items, `asm fn` target clauses, and `prove!` assertions embed AnTT expressions inside `{ ... }` blocks.

## Repository layout

| File | Purpose |
|---|---|
| `README.md` | Overview, Rattle example, and `use-package` installation instructions |
| `LICENSE` | GNU General Public License v2.0 text |
| `rattle-mode.el` | Emacs major mode (`rattle-mode`, `auto-mode-alist` for `.rt`, syntax propertization, font-lock, indentation, defun navigation, `imenu`) |
| `rattle-mode-test.el` | ERT test suite covering comments, raw strings, char literals vs lifetimes, contextual keywords, embedded AnTT blocks, indentation, navigation, `imenu`, and live re-propertization |
| `Makefile` | Targets for strict byte-compilation and running the ERT test suite |
| `.gitignore` | Ignores `*.elc`, editor backups, `.pdc-check-matrix.json`, and `improvement-store*.jsonl*` |

## Commands

Run all checks before finishing any edit:

```sh
make check    # clean, strict byte-compile (-Werror), and run ERT tests
make compile  # byte-compile rattle-mode.el and rattle-mode-test.el with byte-compile-error-on-warn=t
make test     # run ERT tests via emacs --batch
make clean    # remove *.elc files
```

Target compatibility: GNU Emacs 27.1+ with zero third-party package dependencies (built-in libraries only) and zero byte-compiler warnings.

## Architecture and invariants

- **Syntax propertization (`rattle--syntax-propertize`)** mirrors Rattle's compiler lexer (`scan.rt`, `raw.rt`, `literal.rt`) and embedded AnTT scanner (`antt_text.rt`):
  - Nested Rattle `/* ... /* ... */ ... */` block comments and `//` line comments; doc comments (`///`, `//!`, `/** ... */`, `/*! ... */`).
  - Raw strings (`r"..."`, `r#"..."#`, `br#"..."#`, `cr#"..."#`), raw identifiers (`r#ident`), and char/byte-char literals (`'a'`, `'"'`, `'\''`, `b'x'`) propertized with generic string fences (`|`) while leaving lifetimes (`'a`, `'static`, `b'a`) and AnTT primed names (`x'`) untouched.
  - Embedded AnTT blocks (`requires`, `ensures`, `ghost`, `always`, `canceled`, `panics_only_if`, `total_if`, `spec`, `for "..."`, `prove!`) marked with the `rattle-antt-region` text property; AnTT `--` line comments and nested `{- ... -}` block comments use generic comment fences (`!`), `«...»` escaped names use symbol syntax, and `/` is neutralized so `//` and `/*` do not start Rattle comments.
- **Property ownership**: Do not add `rattle-antt-region` to `font-lock-extra-managed-props`; `rattle--syntax-propertize` owns and clears it.
- **`syntax-ppss` safety**: Always wrap explicit-position `(syntax-ppss POS)` calls in `save-excursion` so forward searches (e.g., `rattle--match-attribute`, `rattle-beginning-of-defun`) cannot move point backward and loop infinitely.
- **Indentation**: Follow Rattle's formatter (`INDENT = 4` spaces): contract clauses indent one level under their owning header, body `{` aligns back with the header, `where` aligns with the declaration, and multi-line strings remain untouched.
- **Navigation**: `rattle-end-of-defun` skips over `where` and embedded AnTT clause blocks to land at the end of the function body `{ ... }` or terminating `;`.

## Upstream Rattle specification (`../rattle`)

Rattle and AnTT are neither Rust nor Lean/Agda. When updating syntax, keywords, or formatting rules, check the upstream checkout in `../rattle`:

| For | Read |
|---|---|
| Lexer, keywords, raw strings, embedded AnTT scanner | `../rattle/rattle/compiler/syntax/src/` (`token.rt`, `keyword.rt`, `scan.rt`, `raw.rt`, `literal.rt`, `antt_text.rt`) |
| Parser grammar and contextual keywords (`asm`, `safe`, `pin`, `level`, `logic`, `finally`, clauses) | `../rattle/rattle/compiler/syntax/src/parser/` |
| Canonical indentation and layout rules | `../rattle/rattle/tools/format/src/` and `../rattle/rattle/tools/format/tests/src/cases.rt` |
| Language reference and contract syntax | `../rattle/rattle/docs/REFERENCE.md`, `../rattle/rattle/docs/GUIDE.md`, `../rattle/rattle/compiler/proving/statements/README.md` |
| Writing Rattle / AnTT code | `../rattle/skills/rattle/SKILL.md` and `../rattle/skills/antt/SKILL.md` |

Standalone `.antt` files are a separate language (AnTT) and are outside the scope of `rattle-mode.el`, which handles `.rt` files and their embedded AnTT blocks.
