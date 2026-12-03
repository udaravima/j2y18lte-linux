## Summary
<!-- Briefly describe what this PR changes and why. -->

## Type of Change
- [ ] Coursework / documentation improvement (`course/`, `docs/`)
- [ ] Kernel driver / Device Tree / patch (`drivers/`, `dts/`, `patches/`)
- [ ] postmarketOS / deployment script (`pmos/`, `scripts/`)
- [ ] Hardware bring-up / capstone project

## Verification
- [ ] Tested on real hardware (`SM-J250Y` / variant: ______) OR documentation-only change
- [ ] Shell scripts checked with `sh -n` / `bash -n` (if applicable)
- [ ] Kernel code checked with `checkpatch.pl` (if applicable)

## Safety & Licensing Checklist
- [ ] No proprietary firmware blobs (`*.fw`, `*.mbn`, `*.mdt`, `WCNSS_*`) or device-unique dumps (`efs`, `modemst*`, IMEI, MAC, passwords) are included.
- [ ] No changes touch or instruct touching `mmcblk0p1`–`mmcblk0p44`.
- [ ] Documentation / coursework updated if behavior or hardware status changed.
