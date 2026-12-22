param(
  [Parameter(ValueFromRemainingArguments = $true)]
  [string[]]$CliArgs
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}

function Show-Help {
  @'
DSH 随行 · 桌面管理工具

用法:
  dsh-mobile-admin status
  dsh-mobile-admin url
  dsh-mobile-admin new-code [--ttl 600]
  dsh-mobile-admin devices
  dsh-mobile-admin revoke <deviceId>
  dsh-mobile-admin audit [--limit 30]
  dsh-mobile-admin test-approval [--reason "自定义说明"]

通用选项:
  --data-dir <目录>   桥接状态目录，默认 %DSH_HOME%\mobile-bridge 或 %USERPROFILE%\.dsh\mobile-bridge

new-code 生成一次性配对码；test-approval 只发送一条不会执行任何命令的连通性测试。
'@
}

if (-not $CliArgs -or $CliArgs.Count -eq 0) { Show-Help; exit 0 }
$Command = $CliArgs[0].ToLowerInvariant()
if ($Command -in @('help', '-h', '--help', '/?')) { Show-Help; exit 0 }

function Get-Option([string]$Name, $Default = $null) {
  for ($i = 1; $i -lt $CliArgs.Count - 1; $i++) {
    if ($CliArgs[$i] -eq $Name) { return $CliArgs[$i + 1] }
  }
  return $Default
}

function Get-Positional([int]$Index, $Default = $null) {
  $seen = 0
  for ($i = 1; $i -lt $CliArgs.Count; $i++) {
    $item = $CliArgs[$i]
    if ($item -eq '--ttl' -or $item -eq '--reason' -or $item -eq '--limit' -or $item -eq '--data-dir') { $i++; continue }
    if ($item.StartsWith('--')) { continue }
    if ($seen -eq $Index) { return $item }
    $seen++
  }
  return $Default
}

$baseHome = if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $HOME '.dsh' }
$dataDir = Get-Option '--data-dir' (Join-Path $baseHome 'mobile-bridge')
$runtimeFile = Join-Path $dataDir 'runtime.json'
if (-not (Test-Path -LiteralPath $runtimeFile)) {
  Write-Error "找不到 $runtimeFile。请确认 DSH 手机桥接插件已启用并在运行；若修改过插件的 dataDir，请加 --data-dir。"
  exit 1
}
try {
  $runtime = Get-Content -LiteralPath $runtimeFile -Raw -Encoding UTF8 | ConvertFrom-Json
} catch {
  Write-Error "无法读取 $runtimeFile：$($_.Exception.Message)"
  exit 1
}
$adminTokenFile = if ($runtime.adminTokenFile) { $runtime.adminTokenFile } else { Join-Path $dataDir 'admin-token.txt' }
if (-not (Test-Path -LiteralPath $adminTokenFile)) {
  Write-Error "找不到本机管理令牌文件 $adminTokenFile。"
  exit 1
}
$adminToken = (Get-Content -LiteralPath $adminTokenFile -Raw -Encoding UTF8).Trim()
$cliHost = if ($runtime.listenHost -eq '0.0.0.0') { '127.0.0.1' } else { $runtime.listenHost }
$basePath = [string]$runtime.basePath
if ($basePath -and -not $basePath.StartsWith('/')) { $basePath = '/' + $basePath }
$localUrl = "http://${cliHost}:$($runtime.listenPort)${basePath}"
$headers = @{ 'X-DSH-Admin-Token' = $adminToken }
$utf8 = [System.Text.Encoding]::UTF8

function Invoke-Bridge([string]$Method, [string]$Route, $Payload = $null) {
  $uri = $localUrl + $Route
  $params = @{ Method = $Method; Uri = $uri; Headers = $headers; TimeoutSec = 15 }
  if ($null -ne $Payload) {
    $json = $Payload | ConvertTo-Json -Depth 8 -Compress
    $params.ContentType = 'application/json; charset=utf-8'
    $params.Body = $utf8.GetBytes($json)
  }
  try {
    return Invoke-RestMethod @params
  } catch {
    $detail = $_.Exception.Message
    try {
      if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $detail = $_.ErrorDetails.Message }
      elseif ($_.Exception.Response) {
        $reader = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream(), $utf8)
        $detail = $reader.ReadToEnd()
      }
    } catch {}
    Write-Error "桌面管理请求失败：$detail"
    exit 1
  }
}

switch ($Command) {
  'status' {
    $status = Invoke-Bridge 'GET' '/_admin/status'
    Write-Output "DSH 随行手机桥接：运行中"
    Write-Output "本机 API：$localUrl"
    if ($status.publicBaseUrl) { Write-Output "配置的公网基址：$($status.publicBaseUrl)" }
    Write-Output "已配对设备：$($status.pairedDevices)    在线事件流：$($status.onlineStreams)    待确认权限：$($status.pendingApprovals)"
    Write-Output "手机确认优先，$([math]::Round($status.approvalFallbackMs / 1000)) 秒未响应后交给电脑端。"
  }
  'url' {
    Write-Output "本机 API 基址：$localUrl"
    if ($runtime.publicBaseUrl) { Write-Output "公网 API 基址：$($runtime.publicBaseUrl)" }
    else { Write-Output '公网 API 基址：未在插件配置 publicBaseUrl；手机应填写你映射到公网并启用 HTTPS 的基址。' }
  }
  'new-code' {
    $ttlText = Get-Option '--ttl' '600'
    $ttl = 600
    if (-not [int]::TryParse($ttlText, [ref]$ttl)) { Write-Error '--ttl 必须是整数秒（60–3600）。'; exit 1 }
    $issued = Invoke-Bridge 'POST' '/_admin/pairing/new' @{ ttlSeconds = $ttl }
    $expires = [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$issued.expiresAt).ToLocalTime()
    Write-Output ''
    Write-Output "  一次性配对码：$($issued.code)"
    Write-Output "  有效期至：$($expires.ToString('yyyy-MM-dd HH:mm:ss zzz'))"
    Write-Output ''
    Write-Output '在手机 App 的配对页填写：'
    Write-Output "  服务器地址：$(if ($runtime.publicBaseUrl) { $runtime.publicBaseUrl } else { 'https://你的公网映射域名（不要填 http://127.0.0.1）' })"
    Write-Output "  配对码：$($issued.code)"
    Write-Output '配对码仅可使用一次，成功配对后立即失效。'
  }
  'devices' {
    $result = Invoke-Bridge 'GET' '/_admin/devices'
    if (-not $result.devices -or $result.devices.Count -eq 0) { Write-Output '尚未配对任何手机。'; exit 0 }
    $result.devices | Select-Object id, name, platform, appVersion, createdAt, lastSeenAt,
      @{ Name = '状态'; Expression = { if ($_.revokedAt) { '已撤销' } else { '有效' } } } |
      Format-Table -AutoSize | Out-String -Width 240 | Write-Output
  }
  'revoke' {
    $deviceId = Get-Positional 0
    if (-not $deviceId) { Write-Error '用法：dsh-mobile-admin revoke <deviceId>。设备 ID 可用 devices 查看。'; exit 1 }
    $result = Invoke-Bridge 'POST' "/_admin/devices/$([uri]::EscapeDataString($deviceId))/revoke" @{}
    Write-Output "已撤销设备 $deviceId；该手机会立即失去访问权限。"
  }
  'audit' {
    $limitText = Get-Option '--limit' '30'
    $limit = 30
    if (-not [int]::TryParse($limitText, [ref]$limit)) { Write-Error '--limit 必须是整数。'; exit 1 }
    $result = Invoke-Bridge 'GET' "/_admin/audit?limit=$limit"
    if (-not $result.audit -or $result.audit.Count -eq 0) { Write-Output '暂无审计记录。'; exit 0 }
    $result.audit | Select-Object at, action, deviceName, toolName, outcome |
      Format-Table -AutoSize | Out-String -Width 240 | Write-Output
  }
  'test-approval' {
    $reason = Get-Option '--reason' $null
    $payload = @{}
    if ($reason) { $payload.reason = $reason }
    $result = Invoke-Bridge 'POST' '/_admin/test-approval' $payload
    Write-Output "已创建连通性测试：$($result.id)"
    Write-Output '这是一条测试请求，不会执行任何命令。请打开手机查看并确认；若未处理，超时后会从待确认列表消失。'
  }
  default {
    Show-Help
    exit 2
  }
}
