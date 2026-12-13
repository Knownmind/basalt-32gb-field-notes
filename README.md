# Basalt + Qwen4-35B-A3B on a consumer dual-GPU box: 512K as the 32 GB daily ceiling, plus a 0.7.3 dual-GPU peer bench

Field notes from one machine, with the raw logs. Not an official benchmark.

Author: [Knownmind](https://github.com/Knownmind)

**What's inside** — Basalt engine (0.7.1 / 0.7.3 PEER_ADA self-build) running `Qwen4-35B-A3B-NVFP4` on a RTX 5070 Ti 16 GB + RTX 4070 SUPER 12 GB PCIe pair (no NVLink, both x8). Two eras, **not directly comparable**: the main body is the 0.7.1 / 32 GB era (2×16 GB: 512K daily ceiling, 1M attempt on 64 GB); the follow-up section is a 0.7.3 peer bench taken after the RAM upgrade to 2×24 GB (47 GiB visible).

**TL;DR** — On 31.16 GiB visible RAM and 28 GB of VRAM across two x8 slots, `512K` context (`540672` slots, `kv int8`) is the practical daily ceiling: prefill ≈ 12.6k tok/s, decode ≈ 268 tok/s, 4.8–5.1 GiB free RAM at full load. `1M` needs about 6 GiB more KV and misses by 1.5–2 GiB on 32 GB. Removing the engine's RAM/VRAM reserves buys only noise-level speed and eats the safety margin.

## 中文摘要

- 在 31.16 GiB 可用内存、28 GB 显存（双卡 x8）上，**512K**（540672 槽位、KV int8）是日常可用的上限：prefill 约 12.6k tok/s，decode 约 268 tok/s，满载仍余 4.8～5.1 GiB 内存。
- `1M` 需要多约 6 GiB 的 KV，32 GB 机器缺 1.5～2 GiB，跑不起来；64 GB 实测满载只占约 36 GiB。
- 把 `ram-reserve`／`vram-reserve` 归零只换来 0.9％～1.5％（属于噪声），代价是主卡余量从 1.1 GiB 掉到 0.64 GiB，不建议。
- `checkpoint-pool-mib` 默认 4096 只是预算，实测装载后仅 632 MiB，不必为“省 3.5 GiB”去调它。
- 配置里写 `"alias": "basalt"`，换包时 Magpie／DSH 不用改客户端。
- 客户端缺 `contextWindow` 时会默认 1M，与服务端 540672 不一致，只在接近 1M 时爆 `context_overflow`。
- 0.7.3 双卡 peer 复测（**注意：内存已换 2×24 GB、引擎也换成 0.7.3，与上文 0.7.1／32 GB 数据不可直接对比**）：decode 加权 498.7 t/s，**不比单张 5070 Ti 快**；全默认社区口径会 peer 卡建 CUDA 流 OOM，必须加 `--peer-exclusive`，详见 `results/peer-bench-20261213/`。

## Hardware / software

| Item | Value |
| --- | --- |
| CPU | Ryzen 7 9800X3D |
| RAM | 2×16 GB DDR5 (4 DIMMs ran at 4800 MT/s when 64 GB was installed) |
| GPU 0 | RTX 4070 SUPER 12 GB (drives the display), x8 |
| GPU 1 | RTX 5070 Ti 16 GB (main card), x8 |
| Engine | Basalt 0.7.1 Windows x64, `basalt-bench` fixture `conv` |
| Model | `Qwen4-35B-A3B-NVFP4.basalt` (34,384,266,513 B) and `Qwen4-35B-A3B-Heretic.basalt` (34,371,969,605 B) |
| Config | `gpu "1,0"`, `gpu-mode peer`, `peer-exclusive`, `max-running 1`, `drafter dflash2`, `spec 8`, `expert-cache 5600`, `vram-reserve 512`, `ram-reserve 2048` |

Both cards sit on x8 links in this box, so PCIe expert traffic is a first-order constraint.

## Results

### 512K on a real 32 GB machine (2×16 GB, no RAM filler)

| Run | Reserve | Prefill (tok/s) | Decode (tok/s) | Draft accept | Min free RAM | Main peak (free) | Peer peak (free) |
| --- | --- | ---: | ---: | ---: | ---: | --- | --- |
| r1 | 2048 / 512 | 12,608 | 262 | 64.1% | 5.06 GiB | 15,182 MiB (1,121) | 9,479 MiB (2,803) |
| r2 | 2048 / 512 | 12,586 | 274 | 65.0% | 4.81 GiB | 15,181 MiB (1,122) | 9,466 MiB (2,816) |
| r1 | 0 / 256 | 12,750 | 256 | 64.2% | 4.28 GiB | 15,665 MiB (638) | 9,993 MiB (2,289) |
| r2 | 0 / 256 | 12,669 | 288 | 65.8% | 4.49 GiB | 15,628 MiB (675) | 9,525 MiB (2,757) |

Removing both reserves: prefill +0.9%, decode +1.5% — inside the 256–288 run-to-run band — while the main card's headroom drops from 1.1 GiB to 0.64 GiB. Not worth it.

### 1M context on 64 GB (historical, RAM since removed)

`kv-resident 20480`, `max-context 1048576`, 1,044,531-token prompt (99.6% of the window).

| Run | Prefill | Decode | Accept | Min free RAM |
| --- | ---: | ---: | ---: | ---: |
| r1 | 10,190 | 277 | 63.4% | 25.67 GiB |
| r2 | 10,194 | 307 | 68.3% | 25.68 GiB |
| r3 | 10,169 | 292 | 67.2% | 25.61 GiB |

A full 1M run only occupies about 36 GiB of RAM, so on 64 GB memory is not the wall — the 28 GB of VRAM and the x8 links are. On 32 GB the same run is short by 1.5–2 GiB once you add the extra ~6 GiB of KV.

### Real machine vs simulated 32 GB

Early 512K numbers (291–302 tok/s decode) were taken on a 64 GB box with a RAM filler emulating 32 GB. The real 2×16 GB machine measures 262–274, i.e. 8–9% lower: with less physical RAM, page-locked expert pages and the page cache hit less often. Quote the real-machine values for 32 GB claims.

### Follow-up: dual-GPU peer bench on 0.7.3, taken AFTER the RAM upgrade (2×24 GB, 47 GiB visible — not comparable with the 32 GB numbers above)

Engine rebuilt from the official `v0.7.3` tag with `-DPEER_ADA=ON` and the peer pair re-run on the upgraded RAM. Token-weighted decode **498.7 t/s** (conv 291.7 / struct 694.2 / prose 236.4), prefill 16K 11,453 / 64K 15,708 t/s — **slower than a single 5070 Ti** on the community board (525.8–568.5 t/s weighted decode). The stock `--community` preset cannot even load on this mixed Blackwell+Ada peer pair: without `--peer-exclusive` the engine locks ~15 GiB of page-locked RAM first and then the peer card OOMs creating its CUDA stream. Full report and raw JSON in `results/peer-bench-20261213/`. Single run, cross-version comparison — not a community row.

## Findings worth copying

1. **512K is the daily ceiling at 32 GB, 320K is the rollback.** 512K costs 13.4% of prefill versus 320K with no decode loss; 1M costs another 19.7% of prefill and does not fit.
2. **Don't zero the reserves.** `ram-reserve-mib 0` disables the serving RAM guard (the engine warns: `RAM guard off: low RAM can stop the engine or the machine`) and buys noise-level speed only.
3. **`checkpoint-pool-mib` default 4096 is a budget, not an allocation.** At load the engine held 632 MiB (9 × 63.2 MiB + 1), capped by what the load leaves. Lowering it to 512 MiB frees ~120 MiB, not 3.5 GiB.
4. **KV can only live on the main card.** The engine pins `kv slot cuda0`; in peer mode the second card only computes expert rows. 512K's 6.04 GiB of KV is borrowed from the main card's expert cache (3,667 slots).
5. **Use `alias` to survive pack swaps.** With `"alias": "basalt"` in every model entry, Magpie/DSH keep one model id while you swap the underlying pack; the server reports `model=basalt` on `/health`, `/v1/models` and responses.
6. **Clients that lack `contextWindow` assume 1M.** DSH fell back to 1,048,576 while the server reported 540,672, which only fails at ~1M with `context_overflow`. Set the client value to the server's real `n_ctx`.

## What did not help

- `gpu-share` on the peer card: expert count stayed at 3,315, no effect.
- Forcing `--expert-cache 4800`: 3.7% slower than auto (12 paired samples).
- `kv-ssd`, `relaxed-drafting`: no daily-speed gain.
- KV q4 / nvfp4: no speed gain, quality loss.
- Fixed prefill chunk 16384: 6.4% slower than auto.

## Reproduce

```powershell
# edit the four paths at the top of each script first
pwsh -File scripts\stress512_real32_20261209.ps1      # reserves on
pwsh -File scripts\stress512_real32_noreserve.ps1     # reserves off
```

Each script samples free RAM and both cards every 2 s into `memory.csv`, runs 2 (or 3) rounds, and aborts if free RAM drops below 2 GiB. Configs in `configs/` use `<MODELS>/` as a placeholder for the pack directory.

Windows note: `basalt.exe` needs the CUDA 13.4 `bin\x64` directory on `PATH`, otherwise it fails with `0xC0000135`.

## Caveats

- One machine, one engine build (0.7.1), one bench harness; run-to-run spread is ±16 tok/s on decode, so treat single runs as anecdotes.
- Numbers are throughput only. No quality evaluation was done here.
- The 1M results are historical: the 64 GB kit has been removed and cannot be re-run on this box.

## License

Code and scripts: MIT. Measured data and text: CC BY 4.0. Model weights are not redistributed here; see the upstream Basalt and Qwen4-35B-A3B repositories for their licenses.
