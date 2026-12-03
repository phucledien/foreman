# Verification

Proof files, one per spec or behavior change: `<slug>.md`, with any shots under `<slug>/`.

Each holds a machine line (OS, toolchain, device), a table of checks, and `Command:`, `Exit:`, `Output:` and `Verdict:` blocks for a green run plus a negative control: break one thing on purpose, show the tests go red, restore it, show green. The last block of the file is the final green run.
