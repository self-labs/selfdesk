# diagnostico-windows.ps1
# Diagnostico SOMENTE LEITURA de um PC Windows (nada e alterado).
# Uso do notebook via SSH:
#   ssh <host-windows> 'powershell -NoProfile -ExecutionPolicy Bypass -Command -' < client/diagnostico-windows.ps1
# Ou direto no PowerShell do Windows:
#   [Net.ServicePointManager]::SecurityProtocol='Tls12'; iwr -useb https://raw.githubusercontent.com/self-labs/selfdesk/master/client/diagnostico-windows.ps1 | iex
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
function T($t) { "`n===== $t" }
function GB($b) { [math]::Round($b / 1GB, 1) }
function PastaGB($p) { if (Test-Path $p) { GB ((Get-ChildItem $p -Recurse -Force -File | Measure-Object Length -Sum).Sum) } else { '-' } }

T 'SISTEMA'
$os = Get-CimInstance Win32_OperatingSystem
$cs = Get-CimInstance Win32_ComputerSystem
$dv = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').DisplayVersion
"{0} {1} build {2}.{3} | instalado {4:yyyy-MM-dd} | ligado ha {5:N1} dias" -f $os.Caption, $dv, $os.BuildNumber, (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').UBR, $os.InstallDate, ((Get-Date) - $os.LastBootUpTime).TotalDays
"{0} {1} | RAM {2} GB (livre {3} GB)" -f $cs.Manufacturer, $cs.Model, (GB $cs.TotalPhysicalMemory), [math]::Round($os.FreePhysicalMemory / 1MB, 1)
(Get-CimInstance Win32_Processor | ForEach-Object { "CPU: $($_.Name.Trim()) | $($_.NumberOfCores)c/$($_.NumberOfLogicalProcessors)t | carga $($_.LoadPercentage)%" })
"Plano de energia: " + ((powercfg /getactivescheme) -replace '.*\((.*)\).*', '$1')
"Pagefile: " + ((Get-CimInstance Win32_PageFileUsage | ForEach-Object { "$($_.Name) $($_.AllocatedBaseSize)MB uso pico $($_.PeakUsage)MB" }) -join '; ')

T 'DISCOS'
Get-PhysicalDisk | ForEach-Object {
  $r = $_ | Get-StorageReliabilityCounter
  "{0} | {1} | {2} GB | saude {3} | temp {4}C | desgaste {5}% | erros leitura {6} | horas {7}" -f $_.FriendlyName, $_.MediaType, (GB $_.Size), $_.HealthStatus, $r.Temperature, $r.Wear, $r.ReadErrorsTotal, $r.PowerOnHours
}
Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' } | ForEach-Object { "{0}: {1} | livre {2} de {3} GB ({4:N0}%)" -f $_.DriveLetter, $_.FileSystem, (GB $_.SizeRemaining), (GB $_.Size), (100 * $_.SizeRemaining / [math]::Max($_.Size, 1)) }

T 'ESPACO RECUPERAVEL (GB)'
"Windows\Temp: $(PastaGB "$env:WINDIR\Temp") | SoftwareDistribution\Download: $(PastaGB "$env:WINDIR\SoftwareDistribution\Download") | Lixeira C: $(PastaGB 'C:\$Recycle.Bin')"
Get-ChildItem 'C:\Users' -Directory | ForEach-Object { "Temp de $($_.Name): $(PastaGB "$($_.FullName)\AppData\Local\Temp")" }
"Windows.old: $(PastaGB 'C:\Windows.old')"

T 'TOP 12 PROCESSOS POR RAM'
Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 12 | ForEach-Object { "{0,-28} {1,7:N0} MB  cpu {2,8:N0}s" -f $_.ProcessName, ($_.WorkingSet64 / 1MB), $_.CPU }

T 'INICIALIZACAO (Run, Startup)'
Get-CimInstance Win32_StartupCommand | ForEach-Object { "{0} | {1} | {2}" -f $_.Name, $_.Location, $_.Command }
T 'TAREFAS AGENDADAS FORA DA MICROSOFT (ativas)'
Get-ScheduledTask | Where-Object { $_.State -ne 'Disabled' -and $_.TaskPath -notlike '\Microsoft\*' } | ForEach-Object { "$($_.TaskPath)$($_.TaskName) | $(($_.Actions | ForEach-Object { $_.Execute }) -join ',')" }

T 'SERVICOS AUTOMATICOS PARADOS'
Get-CimInstance Win32_Service | Where-Object { $_.StartMode -eq 'Auto' -and $_.State -ne 'Running' } | ForEach-Object { "$($_.Name) | $($_.DisplayName)" }
T 'SERVICOS DE TERCEIROS RODANDO'
Get-CimInstance Win32_Service | Where-Object { $_.State -eq 'Running' -and $_.PathName -notmatch '\\Windows\\(system32|SysWOW64|servicing)|\\Microsoft\.NET\\|Windows Defender|\\Microsoft\\' } | ForEach-Object { "$($_.Name) | $($_.DisplayName)" }

T 'SEGURANCA'
Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntivirusProduct | ForEach-Object { "Antivirus: $($_.displayName) (estado 0x{0:X})" -f $_.productState }
$mp = Get-MpComputerStatus
if ($mp) { "Defender: tempo real {0} | assinaturas {1:yyyy-MM-dd} | ultima varredura rapida {2:yyyy-MM-dd}" -f $mp.RealTimeProtectionEnabled, $mp.AntivirusSignatureLastUpdated, $mp.QuickScanEndTime }
Get-MpThreatDetection | Select-Object -First 5 | ForEach-Object { "Ameaca: $($_.InitialDetectionTime) $($_.Resources -join ',')" }

T 'WINDOWS UPDATE'
Get-HotFix | Sort-Object InstalledOn -Descending | Select-Object -First 5 | ForEach-Object { "{0} {1:yyyy-MM-dd} {2}" -f $_.HotFixID, $_.InstalledOn, $_.Description }
$rb = @()
if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $rb += 'CBS' }
if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $rb += 'WU' }
"Reboot pendente: " + $(if ($rb) { $rb -join ',' } else { 'nao' })

T 'EVENTOS (7 dias)'
$desde = (Get-Date).AddDays(-7)
"Desligamentos inesperados (41/6008): " + (Get-WinEvent -FilterHashtable @{LogName = 'System'; Id = 41, 6008; StartTime = $desde }).Count
"Erros de disco/NTFS (7,51,55,153): " + (Get-WinEvent -FilterHashtable @{LogName = 'System'; ProviderName = 'disk', 'Ntfs', 'Microsoft-Windows-Ntfs'; Id = 7, 51, 55, 153; StartTime = $desde }).Count
"Travamentos de app (1000/1002): " + (Get-WinEvent -FilterHashtable @{LogName = 'Application'; Id = 1000, 1002; StartTime = $desde }).Count
Get-WinEvent -FilterHashtable @{LogName = 'Application'; Id = 1000; StartTime = $desde } | ForEach-Object { $_.Properties[0].Value } | Group-Object | Sort-Object Count -Descending | Select-Object -First 5 | ForEach-Object { "  crash: $($_.Name) x$($_.Count)" }
Get-WinEvent -FilterHashtable @{LogName = 'System'; Level = 1, 2; StartTime = $desde } | Group-Object ProviderName | Sort-Object Count -Descending | Select-Object -First 8 | ForEach-Object { "  erro sistema: $($_.Name) x$($_.Count)" }
$boot = Get-WinEvent -FilterHashtable @{LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 5
if ($boot) { "Tempo de boot (ultimos 5, s): " + (($boot | ForEach-Object { [math]::Round(([xml]$_.ToXml()).Event.EventData.Data[1].'#text' / 1000, 0) }) -join ', ') }
$rel = Get-CimInstance Win32_ReliabilityStabilityMetrics | Sort-Object TimeGenerated -Descending | Select-Object -First 1
if ($rel) { "Indice de confiabilidade: {0:N1}/10" -f $rel.SystemStabilityIndex }

T 'INTEGRIDADE DA IMAGEM (DISM CheckHealth, so leitura)'
(Repair-WindowsImage -Online -CheckHealth).ImageHealthState

T 'PROGRAMAS INSTALADOS'
$apps = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' | Where-Object { $_.DisplayName -and -not $_.SystemComponent }
"Total: $($apps.Count)"
$apps | Sort-Object DisplayName -Unique | ForEach-Object { "{0} {1}" -f $_.DisplayName, $_.DisplayVersion }
