# Basalt 双卡 Peer 基准（RTX 5070 Ti 主卡 + RTX 4070 SUPER peer）

> 文档状态：**一次性实测报告**｜日期 2026-12-13｜引擎 0.7.3 PEER_ADA（自编译，commit `fc721dec25`）
> 口径说明：**不是官方 community preset**。本机双卡必须加 `--peer-exclusive` 才能加载（原因见 §5），而官方 preset 禁止任何引擎参数，故本结果**不可提交社区榜单**，仅供同硬件参考。

## 1. 结论

1. 双卡 peer 在本机**能跑通**，但**不比单张 5070 Ti 快**：token 加权 decode **498.7 t/s**，低于社区榜上同型号单卡 Windows 行的 525.8～568.5 t/s。
2. prefill 也偏低：16K **11,453 t/s**、64K **15,708 t/s**（单卡社区行 9,193～13,459、9,922～18,256）。
3. 判断：19.6 GiB 的专家＋稠密权重在 16 GB 单卡上本来就靠 RAM 兜底，双卡把专家摊到 12 GB 的 4070 SUPER 上，**换来的收益被「主卡专家缓存变小 + 跨卡 PCIe 访问」抵消**。peer 模式更适合「单卡彻底放不下、且两卡同架构」的场景。
4. 顺带确认一个引擎层面的坑：不加 `--peer-exclusive` 时，peer 卡建 CUDA 流会 OOM（§5），这是社区 preset 在本机直接跑不起来的原因。

## 2. 硬件

| 项 | 值 |
| --- | --- |
| CPU | AMD Ryzen 7 9800X3D（8 核 16 线程） |
| 内存 | 47.16 GiB 可见（2×24 GB DDR5-6400） |
| 主卡 | RTX 5070 Ti 16,303 MiB，sm_120，300 W 上限 |
| Peer | RTX 4070 SUPER 12,282 MiB，sm_89，220 W 上限 |
| 链路 | 双卡 PCIe，无 NVLink |
| 系统 | Windows 11，驱动 621.47 |

## 3. 引擎与参数

- 源码：官方 `v0.7.3` tag（commit `fc721dec25`），独立 clone `E:\AI\Basalt\basalt-src-073-peer`
- 构建：`-DBASALT_MODELS=qwen4exp -DPEER_ADA=ON`，CUDA 13.4 / MSVC 19.44，arch 120（peer 核额外编译 sm_89）
- 构建目录：`E:\AI\Basalt\build-073-peer-bench`
- 模型：`Qwen4-35B-A3B-NVFP4.basalt`（官方包，34.4 GB，专家 NVFP4）

实际引擎参数（与社区 preset 的差异已标粗）：

```
--gpu 0,1 --gpu-mode peer --kv int8 --max-context 66661 \
**--peer-exclusive** **--expert-cache 5600** **--vram-reserve-mib 512** **--ram-reserve-mib 2048**
```

`CUDA_VISIBLE_DEVICES=1,0`：物理 1 号（5070 Ti）排第一作主卡，物理 0 号（4070 SUPER）作 peer。

## 4. 结果

引擎加载 19.6 GiB 权重用 8 s，就绪 25 s。

| 测试 | t/s | accept % | draft len |
| --- | ---: | ---: | ---: |
| pp16384 | 11,453 | – | – |
| pp65536 | 15,708 | – | – |
| tg conv | 291.7 | 65.0 | 2.31 |
| tg struct | 694.2 | 94.1 | 6.82 |
| tg prose | 236.4 | 59.9 | 1.42 |

（pp 为 engine 口径；wall 口径分别为 10,503 / 14,700 t/s）

**token 加权 decode**：9,423 tokens / 18.9 s = **498.7 t/s**

### 与社区榜同型号单卡行对比（仅供参考，不同版本/参数，不可直接相减）

| 来源 | decode 加权 | conv | struct | prose | pp16k | pp64k |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 本机双卡 peer（0.7.3，本报告） | 498.7 | 291.7 | 694.2 | 236.4 | 11,453 | 15,708 |
| glasscricketbat 单卡（0.7.2，Windows） | 568.5 | 345.7 | 777.0 | 259.2 | 13,459 | 18,256 |
| local-5070ti 单卡（0.7.1，Windows） | 525.8 | 273.8 | 697.1 | 265.3 | 9,193 | 9,922 |

## 5. 为什么不能作为社区行提交

官方 `--community` preset 固定口径，**只接受** `--model`／`--submitter`／`--community-dir`／`--fixtures`／`--logs`／`--print-command`，任何引擎参数都会被拒绝；仓库 CI 门禁（`docs/ci/community-automerge.md`）也要求行里的 `engine_args` 只含 `--gpu`／`--gpu-mode`／`--gpu-share`／`--max-context`／`--kv`。

而全默认参数在本机双卡会直接失败：

```
basalt: FileExpertSource: allocating 15.45 GiB page-locked cache complement
basalt: error: peer experts: stream: out of memory
```

三次对照（同引擎、同包、同双卡）：

| 参数 | RAM copy target | 页锁内存 | 结果 |
| --- | ---: | ---: | --- |
| 全默认（社区口径） | 5.7 GiB | 15.45 GiB | ❌ peer 卡建 CUDA 流 OOM |
| 仅 `--peer-exclusive` | 0.0 GiB | 9.88 GiB | ✅ READY，剩 809 MiB 显存 |
| 本报告参数 | 0.0 GiB | 9.35 GiB | ✅ READY，剩 2,783 MiB 显存 |

根因判断：不加 `--peer-exclusive` 时引擎同时在 RAM 保留一份专家副本，先锁走 ~15 GiB 页锁内存，随后在 peer 卡上 `cudaStreamCreateWithFlags` 返回 `cudaErrorMemoryAllocation`（该调用是 peer 设备上的第一个 CUDA 调用，即主上下文创建失败）。这是「混合架构 peer ＋ 大页锁补集」路径上的问题。

另注：官方 `platforms.md` 列出可用 sm_89 卡作 peer 的模型是 Flash-Next／GLM-5.3-Flash／DeepSeek／Hy4-flash，**Qwen4-35B-A3B 不在其中**；qwen4 文档也写「多卡在本模型上未做测量」。属官方未覆盖的组合。

## 6. 复现

```powershell
# 构建（一次性）
E:\AI\Basalt\configure-073-peer-bench.bat
E:\AI\Basalt\build-073-peer-bench.bat

# 跑分
E:\AI\bench\scripts\basalt\run-basalt-peer-local.ps1
```

原始输出：`E:\AI\bench\data\logs\20261213-basalt-peer-community\peer-local-20261213-190842.log`
引擎日志：`E:\AI\bench\data\logs\20261213-basalt-peer-community\engine-20261213-190842\engine.log`

## 7. 未验证 / 风险

- 只跑了 1 次（`-r 1`），无重复测量，不满足「每档 ≥5 次取均值」的内部测速纪律；单次数据不能用于版本比较。
- 未测单卡同参数对照（缺「同引擎同包、单卡 vs 双卡」的严格 AB），所以 §1 的对比是跨来源的，只能定性。
- 未做质量（KLD）与长稳测试。
