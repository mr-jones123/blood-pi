This is a Blood package (`package.blood` + `.blood` files).
Run `blood guide` for syntax/laws, `blood guide std` for typed stdlib signatures, and `blood guide list` for all topics.
Use `blood guide style` and `blood guide naming` as the review standard for Blood code. Use `snake_case` for files, functions, and fields, `UpperCamel` for types and variants, and `*_tests.blood` for test files. Mark visibility explicitly with `pub` or `priv`, prefer borrowing when no copy is needed, and use enums to rule out invalid combinations of state.

Run `blood check` and `blood test` after edits (both auto-sync disk). Run `blood lint` before shipping code. A clean lint run does not replace review against the style and naming guides.
