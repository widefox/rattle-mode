<!-- Copyright (C) 2026 Johnathon Weare -->
<!-- Author: Johnathon Weare <jrweare@gmail.com> -->
<!-- SPDX-License-Identifier: GPL-2.0-only -->

# rattle-mode

An Emacs major mode for the [Rattle](https://github.com/anthropics/rattle) programming language (`.rt` files), including embedded AnTT contract and proof blocks inside `{ ... }`. For standalone `.antt` files, see [antt-mode](https://github.com/widefox/antt-mode).

- **Version:** 0.1
- **Author:** Johnathon Weare (<jrweare@gmail.com>)
- **Repository:** <https://github.com/widefox/rattle-mode>
- **Rattle homepage:** <https://github.com/anthropics/rattle>
- **Requirements:** GNU Emacs 27.1+ (zero third-party package dependencies)

## Example

```rattle
/// Clamps `value` to the inclusive range `[lo, hi]`.
#[total]
pub fn clamp(value: u64, lo: u64, hi: u64) -> u64
    requires { lo ≤ hi }
    ensures { (lo ≤ result) × (result ≤ hi) }
{
    if value < lo {
        lo
    } else if value > hi {
        hi
    } else {
        value
    }
}

pub struct Even {
    n: u8,
    ghost even: { n % 2 ≡ 0 },
}
```

## Features

- **Rattle syntax propertization** matching Rattle's lexer: `//` line comments, nested `/* ... */` block comments, doc comments (`///`, `//!`, `/**`, `/*!`), raw strings (`r"..."`, `r#"..."#`, `br#"..."#`, `cr#"..."#`), raw identifiers (`r#ident`), and char/byte-char literals distinguished from lifetimes (`'a`, `'static`).
- **Embedded AnTT highlighting** inside `requires`, `ensures`, `ghost`, `always`, `canceled`, `panics_only_if`, `total_if`, `spec`, `for "..."`, and `prove!` blocks, including AnTT `--` line comments, nested `{- ... -}` block comments, `«...»` escaped identifiers, primed identifiers (`x'`), and Unicode operators.
- **Indentation** following Rattle's 4-space formatter (`rattle-indent-offset`, `rattle-indent-method-chain`).
- **Navigation and outline support**: `beginning-of-defun` / `end-of-defun` skip `where` and contract clauses to reach function bodies, plus `imenu` entries for functions, types, traits, impls, constants, statics, modules, macros, and `ghost` items.

## Installation

### With `use-package` and `:vc` (Emacs 30+)

From GitHub:

```elisp
(use-package rattle-mode
  :vc (:url "https://github.com/widefox/rattle-mode" :rev :newest)
  :mode ("\\.rt\\'"))
```

From a local checkout:

```elisp
(use-package rattle-mode
  :vc (:url "file:///path/to/rattle-mode" :rev :newest)
  :mode ("\\.rt\\'"))
```

### With `use-package` and `:load-path` (Emacs 27.1+)

Clone the repository:

```sh
git clone https://github.com/widefox/rattle-mode /path/to/rattle-mode
```

Then load it from your Emacs init file:

```elisp
(use-package rattle-mode
  :load-path "/path/to/rattle-mode"
  :mode ("\\.rt\\'"))
```

### Customization

Optional customization via `:custom`:

```elisp
(use-package rattle-mode
  :load-path "/path/to/rattle-mode"
  :mode ("\\.rt\\'")
  :custom
  (rattle-indent-offset 4)
  (rattle-indent-method-chain t)
  (rattle-format-command "rattle_format"))
```

## Development

```sh
make check    # clean, strict byte-compile (-Werror), and run ERT tests
make compile  # byte-compile rattle-mode.el and rattle-mode-test.el with warnings as errors
make test     # run the ERT test suite in batch Emacs
make clean    # remove *.elc files
```

## Related

- [Rattle](https://github.com/anthropics/rattle) — Upstream Rattle language, compiler, and AnTT proof assistant (Anthropic research preview).
- [antt-mode](https://github.com/widefox/antt-mode) — GNU Emacs (29.1+) major mode for standalone AnTT proof assistant files (`.antt`), including the `"antt"` Quail Unicode input method, CLI helpers, and Eglot (`antt lsp`) support.

## Author

Johnathon Weare <<jrweare@gmail.com>>

## License

Copyright (C) 2026 Johnathon Weare.

Licensed under the GNU General Public License v2.0 only (`SPDX-License-Identifier: GPL-2.0-only`). See [LICENSE](LICENSE) for the full license text.
