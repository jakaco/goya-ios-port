#!/bin/bash
# Rewrite pre-UAL ("divided" syntax) ARM mnemonics to UAL in place, for LLVM's
# assembler: ldr/str<cond><size> -> ldr/str<size><cond>, ldm/stm<cond><mode> ->
# ldm/stm<mode><cond>, <dp-op><cond>s -> <dp-op>s<cond>.
# Examples: ldrneb -> ldrbne, ldmeqfd -> ldmfdeq, subges -> subsge.
# Usage: divided-to-ual.sh file...
C='eq|ne|cs|hs|cc|lo|mi|pl|vs|vc|hi|ls|ge|lt|gt|le|al'
L='(\s*(?:[A-Za-z_.0-9]+:)?\s*)'
DP='add|adc|sub|sbc|rsb|rsc|and|orr|eor|bic|mov|mvn|mul|mla|lsl|lsr|asr|ror'
exec perl -i -pe "s/^$L(ldr|str)($C)(bt|b|h|sb|sh|t|d)(\s)/\$1\$2\$4\$3\$5/i; s/^$L(ldm|stm)($C)(fd|fa|ed|ea|ia|ib|da|db)(\s)/\$1\$2\$4\$3\$5/i; s/^$L($DP)($C)s(\s)/\$1\$2s\$3\$4/i" "$@"
