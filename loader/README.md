# GoyaDarwinBoot (snapshot)

A copy of `Platform/Samsung/GoyaWifiPkg/Application/GoyaDarwinBoot/` from the edk2-goyawifi worktree
(`wt-rebase`, branch `ios/goya-darwin-boot`, uncommitted there), kept here so the private repo has the loader.
`GoyaWifi.dsc.patch` adds it to the DSC (it is not part of the FD). `scripts/build-goyadarwinboot.sh` builds
from the worktree, not from this copy; copy changes back before building.
