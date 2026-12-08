# Local password generator

`/password/` generates 1–20 passwords of 4–128 printable ASCII characters. Enable character classes, set minimum counts, add custom allowed characters or exclusions, and specify required characters (duplicates express minimum repetition, not a contiguous string). Up to 10 literal blocks may be fixed at the start, end or a 1-based position. Blocks count toward minima; matching overlaps are accepted and conflicting overlaps reject. Characters in advanced fixed-position blocks must belong to the allowed alphabet. Excluded/disabled characters and impossible length requirements reject.

Uses `crypto.getRandomValues` exclusively, with rejection sampling for unbiased bounded indices and Fisher–Yates shuffling of free slots. Required occurrences and class minima are constructed before random fill/shuffle; this is **not a uniform distribution over all passwords satisfying a policy**. Fixed text, minima and required patterns constrain unpredictability; no entropy score or strength guarantee is presented. A fully fixed result is explicitly labelled as having no randomness. Use longer fully random passwords and a password manager where possible.

No network connections, persistence, analytics or logging of generated values. Generated passwords are immediately visible; there is no show/hide control. Editing rules clears previous output; Reset clears custom rules and generated output. Clipboard is written only on an explicit Copy click and is not automatically cleared. Page exit clears displayed values, but JavaScript memory erasure, OS clipboard history and browser/password-manager behaviour are outside the page's guarantees. No automatic password downloads or browser storage.

Templates contain exactly one literal `<marker>`. The generated 4–128-character portion replaces that marker; its length is independent of literal prefix/suffix text, and the UI shows total length. Up to 256 printable ASCII template characters are accepted. Character classes, minima, exclusions, required occurrences and advanced fixed positions apply only to the generated portion. Template literals may contain excluded characters and are never silently edited. Default exclusions are `/`, `@`, `&`, `%`, `$`; users may edit/clear them and Reset restores the defaults.

The generated portion defaults to 4 characters; template prefix/suffix length is additional.

Symbol controls are separate: **Easy symbols** (`- + . * _ ? =`) and **Other special characters** (the remaining ASCII punctuation, subject to exclusions). Both groups are enabled by default; easy symbols default to a minimum of 0, other special characters to 1. Each checkbox and minimum is independent. Disable the other-special group to restrict punctuation to the easier set.

Generated passwords and the Generate / Regenerate and Copy controls sit above the rules so results remain easy to find.
