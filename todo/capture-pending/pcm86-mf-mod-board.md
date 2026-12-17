# A modified PC-9801-86 (the 86B kit) as an OSD output option: no measurement of a modified board.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The 86B modification kit (MF残党(仮, V2 work manual 「86B改造キットV2 作業手順書」,
https://drive.google.com/file/d/1zDvl14IFZPH72fvSsDcgbSuLy5UcIQRP/view, linked from
https://www.kadenken.com/view/item/000000001755) states its aims as 「信号レベルの拡大と出力ノイズの減少
(= S/N向上)、ワイドレンジ化」 (a higher signal level, lower output noise, a wider frequency range). It
bypasses the uPC1406HA electronic volumes (「電子ボリューム最大で固定するのと同じ状態」, the same as
the volumes fixed at maximum), removes the XRU4066 switch, moves the OPNA's SSG AVCC (pin 28) off the
C-bus +5 V, changes gain resistors (R84 13 kΩ to 30 kΩ among others) and the output stage's op-amps
and capacitors. It publishes no level, response or noise figures. The core has no analog noise to
remove, so the audible part an option could model is the response and the level; both need numbers.
**Xe10 capture:** the XAUD kit (`tools/hwprobe/xe10t/README.md` "XE10B.COM: the line-out session")
on a board with the kit fitted, beside a stock board's run (`docs/probes/XAUD-XE10-HF.TXT`,
`-HEADRM1.TXT`): the HF rows give the response, HEADRM the per-source levels.
**Done when:** a modified board's XAUD capture is committed and either an OSD option reproduces it
(a compile-time filter set and an output gain after the one clamp, raised to the maintainer) or the
measured difference is recorded as not modelled.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- hobbyist page or inference, https://redbloodcell.tistory.com/377: Board parts and analog path from a teardown page (a mirror of the radioc page): YAMAHA YM3433B 'PCM data/channel separater', Burr-Brown PCM61P x2 (18-bit D/A, 108 dB dynamic range), NEC uPC1406HA x6 (volume), Oki 32 KB DRAM as the PCM FIFO buffer, XRU4066BF, and YM3016 for the OPNA.
