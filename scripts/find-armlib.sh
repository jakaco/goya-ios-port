#!/bin/bash
F=$(find $HOME/goya-edk2 -name ArmLib.h 2>/dev/null | grep -v Build | head -3)
echo "LIB=$F"
for f in $F; do grep -n "ArmDisableCachesAndMmu\|ArmCleanInvalidateDataCache\|ArmInvalidateInstructionCache\|ArmInvalidateTlb\|ArmDisableInterrupts\|ArmDisableFiq\|ArmDisableMmu" "$f"; done
