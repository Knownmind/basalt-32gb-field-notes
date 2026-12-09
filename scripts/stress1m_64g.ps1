$ErrorActionPreference = 'Continue'
$env:PATH = 'C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v13.4\bin\x64;C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v13.4\bin;' + $env:PATH
$R = 'E:\AI\logs\stress1m-64g-20261209'
$Bin = 'E:\AI\basalt-kvssd\bin'
$Model = 'E:/AI/Models/Basalt/Qwen4-35B-A3B-NVFP4.basalt'
$Fix = 'E:\AI\Basalt\basalt-v0.7.1-windows-x64\data\bench'
$P = 1028000
New-Item -ItemType Directory -Force -Path $R | Out-Null
Set-Content -LiteralPath "$R\memory.csv" -Value 'time,tag,avail_gib,commit_gib,ws_gib,main_used,peer_used' -Encoding utf8
function L($m){ ("[{0}] {1}" -f (Get-Date).ToString('HH:mm:ss'), $m) | Tee-Object -FilePath "$R\run.log" -Append }
function StopEngines { Get-Process basalt,basalt-bench -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }; Start-Sleep -Seconds 8 }
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class S1Mem {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Auto)]
  public class Stat {
    public uint dwLength = 64;
    public uint dwMemoryLoad;
    public ulong ullTotalPhys, ullAvailPhys, ullTotalPageFile, ullAvailPageFile, ullTotalVirtual, ullAvailVirtual, ullAvailExtendedVirtual;
  }
  [DllImport("kernel32.dll", CharSet=CharSet.Auto, SetLastError=true)]
  public static extern bool GlobalMemoryStatusEx(Stat s);
  public static double[] Read() {
    Stat s = new Stat(); GlobalMemoryStatusEx(s);
    return new double[] { s.ullAvailPhys / 1073741824.0, (s.ullTotalPageFile-s.ullAvailPageFile) / 1073741824.0 };
  }
}
'@
function RunBench($tag){
  L "$tag 起（p=$P, ctx=1048576, kv-resident 20480, ec auto）"
  $argv = @('--model',$Model,'-t','conv','-p',"$P",'--fixtures',$Fix,'--logs',"$R\$tag",'--',
            '--gpu','1,0','--gpu-mode','peer','--max-context','1048576','--kv','int8',
            '--kv-resident','20480','--drafter','dflash2','--spec','8','--peer-exclusive')
  $p = Start-Process -FilePath "$Bin\basalt-bench.exe" -ArgumentList $argv -RedirectStandardOutput "$R\$tag.out" -RedirectStandardError "$R\$tag.err" -WindowStyle Hidden -PassThru
  $minAvail=[double]::MaxValue; $maxPf=0; $minMain=99999; $minPeer=99999; $maxMain=0; $maxPeer=0
  while(-not $p.HasExited){
    $m=[S1Mem]::Read(); $avail=[math]::Round($m[0],3); $pf=[math]::Round($m[1],3)
    $q = nvidia-smi --query-gpu=index,memory.used --format=csv,noheader
    $main=0;$peer=0
    foreach($line in $q){ $parts=$line -split ','; if($parts[0].Trim() -eq '0'){$peer=[int]($parts[1] -replace ' MiB','')}; if($parts[0].Trim() -eq '1'){$main=[int]($parts[1] -replace ' MiB','')} }
    $ws=(Get-Process basalt,basalt-bench -ErrorAction SilentlyContinue | Measure-Object -Property WorkingSet64 -Sum).Sum/1GB
    Add-Content -LiteralPath "$R\memory.csv" -Value ('{0},{1},{2:N2},{3:N2},{4:N2},{5},{6}' -f (Get-Date).ToString('HH:mm:ss'),$tag,$avail,$pf,$ws,$main,$peer) -Encoding utf8
    if($avail -lt $minAvail){$minAvail=$avail}; if($pf -gt $maxPf){$maxPf=$pf}
    if((16303-$main) -lt $minMain){$minMain=16303-$main}
    if((12282-$peer) -lt $minPeer){$minPeer=12282-$peer}
    if($main -gt $maxMain){$maxMain=$main}; if($peer -gt $maxPeer){$maxPeer=$peer}
    if($avail -lt 3){ L "$tag 物理可用跌破 3 GiB，主动停止"; Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; break }
    Start-Sleep -Seconds 2
  }
  $p.WaitForExit()
  $tg=(Select-String -LiteralPath "$R\$tag.out" -Pattern 'tg conv|pp1|accept|tok/s' -ErrorAction SilentlyContinue) | ForEach-Object { $_.Line }
  L ("{0} 退出码 {1} | 最低可用 {2} GiB | 提交峰值 {3} GiB | 主卡峰值 {4}MiB（余 {5}） 副卡峰值 {6}MiB（余 {7}）" -f $tag,$p.ExitCode,[math]::Round($minAvail,2),[math]::Round($maxPf,2),$maxMain,$minMain,$maxPeer,$minPeer)
  L "$tag 指标: $($tg -join ' | ')"
  StopEngines
}
try {
  StopEngines
  L ("基准：物理可用 {0} GiB，总 {1} GiB" -f [math]::Round(([S1Mem]::Read())[0],2), [math]::Round((Get-CimInstance Win32_OperatingSystem).TotalVisibleMemorySize/1MB,2))
  RunBench 'm1m-r1'
  RunBench 'm1m-r2'
  RunBench 'm1m-r3'
} finally { StopEngines }
L '1M 压测结束'
