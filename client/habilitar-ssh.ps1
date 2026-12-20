# habilitar-ssh.ps1
# Habilita o OpenSSH Server num PC Windows com login somente por chave e PowerShell padrao.
# Guia: README.md deste repositorio, secao "Utilitarios Windows".
#
# Uso (PowerShell como Administrador):
#   [Net.ServicePointManager]::SecurityProtocol='Tls12'; iwr -useb https://raw.githubusercontent.com/self-labs/selfdesk/master/client/habilitar-ssh.ps1 -OutFile $env:TEMP\habilitar-ssh.ps1; powershell -NoProfile -ExecutionPolicy Bypass -File $env:TEMP\habilitar-ssh.ps1 -Chave 'ssh-ed25519 AAAA... usuario@host'
#
# Restringindo a porta 22 somente ao IP/CIDR de um servidor ponte:
#   powershell -NoProfile -ExecutionPolicy Bypass -File $env:TEMP\habilitar-ssh.ps1 -Chave 'ssh-ed25519 AAAA... usuario@host' -Ponte '192.0.2.10'
#
# Parametros:
#   -Chave         chave publica SSH a autorizar em administrators_authorized_keys (obrigatoria)
#   -Ponte         IP ou CIDR autorizado na porta 22; vazio mantem a regra padrao do OpenSSH
#   -NomeRegra     nome da regra de firewall quando -Ponte e usado (padrao: selfdesk-ssh)
#   -RemoverChave  trecho opcional para remover uma chave antiga de administrators_authorized_keys

param(
  [Parameter(Mandatory = $true)]
  [ValidateNotNullOrEmpty()]
  [string]$Chave,

  [string]$Ponte = '',

  [string]$NomeRegra = 'selfdesk-ssh',

  [string]$RemoverChave = ''
)

$ErrorActionPreference = 'Stop'

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
  Write-Host 'ERRO: abra o PowerShell como Administrador.' -ForegroundColor Red
  exit 1
}

Write-Host '>> 1/5 instalando OpenSSH Server'
$cap = Get-WindowsCapability -Online -Name 'OpenSSH.Server*'
if ($cap.State -ne 'Installed') {
  Add-WindowsCapability -Online -Name $cap.Name | Out-Null
}

Write-Host '>> 2/5 ligando o servico'
Set-Service sshd -StartupType Automatic
Start-Service sshd

Write-Host '>> 3/5 configurando firewall (porta 22)'
if ($Ponte) {
  Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue | Disable-NetFirewallRule
  Get-NetFirewallRule -Name $NomeRegra -ErrorAction SilentlyContinue | Remove-NetFirewallRule
  New-NetFirewallRule -Name $NomeRegra -DisplayName "SSH somente de $Ponte" -Direction Inbound -Protocol TCP -LocalPort 22 -RemoteAddress $Ponte -Action Allow -Profile Any | Out-Null
} else {
  $regra = Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue
  if ($regra) {
    Enable-NetFirewallRule -Name 'OpenSSH-Server-In-TCP'
  } else {
    New-NetFirewallRule -Name $NomeRegra -DisplayName 'OpenSSH Server (TCP-In)' -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow -Profile Any | Out-Null
  }
}

Write-Host '>> 4/5 chave publica e login somente por chave'
# Quem roda este script e administrador (checado acima): no Windows, membros do grupo
# Administradores usam C:\ProgramData\ssh\administrators_authorized_keys.
$ak = 'C:\ProgramData\ssh\administrators_authorized_keys'
if ($RemoverChave -and (Test-Path $ak)) {
  Set-Content -Path $ak -Encoding ascii -Value (Get-Content $ak | Where-Object { $_ -notmatch [regex]::Escape($RemoverChave) })
}
if (-not (Test-Path $ak) -or -not (Select-String -Path $ak -SimpleMatch $Chave -Quiet)) {
  Add-Content -Path $ak -Value $Chave -Encoding ascii
}
icacls $ak /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null

$cfg = 'C:\ProgramData\ssh\sshd_config'
$txt = Get-Content $cfg -Raw
if ($txt -notmatch '(?m)^PasswordAuthentication no') {
  $txt = $txt -replace '(?m)^#?PasswordAuthentication .*$', 'PasswordAuthentication no'
  if ($txt -notmatch '(?m)^PasswordAuthentication no') {
    $txt = "PasswordAuthentication no`r`n" + $txt
  }
  Set-Content -Path $cfg -Value $txt -Encoding ascii
}

Write-Host '>> 5/5 PowerShell como shell padrao'
New-Item -Path 'HKLM:\SOFTWARE\OpenSSH' -Force | Out-Null
New-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -Value 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -PropertyType String -Force | Out-Null
Restart-Service sshd

$ips = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
  $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' -and $_.PrefixOrigin -ne 'WellKnown'
}).IPAddress -join ','

Write-Host ''
Write-Host '== PRONTO:' -ForegroundColor Green
Write-Host ("PC={0} USUARIO={1} IP={2} SSHD={3}" -f $env:COMPUTERNAME, $env:USERNAME, $ips, (Get-Service sshd).Status)
