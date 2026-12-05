# setup-github.ps1: put Kenai OS on GitHub in one go, from your Windows PC.
#
#   1. Unzip kenai-os.zip, open PowerShell in that folder, run:
#        Set-ExecutionPolicy -Scope Process Bypass; .\setup-github.ps1
#   2. A browser opens once to sign in to GitHub. That's the only thing to click.
#
# What it does:
#   - installs Git, GitHub CLI and cosign if missing (winget)
#   - uses/creates github.com/<you>/kenaios (public = free CI minutes; no secrets in the code)
#   - makes your two keys ON THIS PC: image-signing (cosign) + Kenai Secure Boot (openssl)
#   - stores both private keys as encrypted GitHub secrets, then DELETES them here
#   - commits the public halves, pushes everything, starts the first build
#   - puts the files for your BIOS USB stick in Desktop\Kenai-BIOS-keys
# Safe to re-run: existing repo/secrets/keys are reused, never overwritten blindly.
param([string]$Repo = 'kenaios')
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
try { Start-Transcript -Force -Path (Join-Path $PSScriptRoot 'kenai-setup.log') | Out-Null } catch {}   # Claude reads this log
function Step($m) { Write-Host "`n== $m" -ForegroundColor Cyan }
function Refresh-Path { $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User') }
function Need($cmd, $id) {
  if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
    Write-Host "installing $id ..."
    winget install --id $id --exact --silent --accept-package-agreements --accept-source-agreements | Out-Null
    Refresh-Path
    if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) { throw "$cmd still not found after installing $id. Close PowerShell, reopen, run again." }
  }
}
# Native tools (git, gh) print progress on stderr; Windows PowerShell 5.1 would treat that
# as a fatal error under 'Stop'. So natives run with 'Continue' and we check exit codes ourselves.
function Run { $ErrorActionPreference = 'Continue'; & $args[0] @($args | Select-Object -Skip 1); if ($LASTEXITCODE -ne 0) { throw "$($args -join ' ') failed ($LASTEXITCODE)" } }
function Probe { $ErrorActionPreference = 'Continue'; & $args[0] @($args | Select-Object -Skip 1) 2>&1 | Out-Null; return $LASTEXITCODE }

Step 'Tools'
Need git Git.Git; Need gh GitHub.cli
# cosign: winget installs it as a "portable" app whose PATH link often isn't visible until a new
# session, so look in winget's folders, else download the official Windows binary next to this script.
if (-not (Get-Command cosign -ErrorAction SilentlyContinue)) {
  $c = @(Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\cosign.exe') +
       @(Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages') -Recurse -Filter 'cosign*.exe' -ErrorAction SilentlyContinue | ForEach-Object FullName) |
       Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
  if (-not $c) {
    $c = Join-Path $PSScriptRoot '.tools\cosign.exe'
    New-Item -ItemType Directory -Force (Split-Path $c) | Out-Null
    Write-Host 'downloading cosign from github.com/sigstore/cosign ...'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -UseBasicParsing 'https://github.com/sigstore/cosign/releases/latest/download/cosign-windows-amd64.exe' -OutFile $c
  }
  $env:Path = (Split-Path $c) + ';' + $env:Path
  if ((Split-Path $c -Leaf) -ne 'cosign.exe') { Set-Alias cosign $c }
}
& { $ErrorActionPreference = 'Continue'; cosign version 2>&1 | Select-Object -First 3 | Out-Host }
$openssl = (Get-Command openssl -ErrorAction SilentlyContinue).Source
if (-not $openssl) { $openssl = Join-Path (Split-Path (Split-Path (Get-Command git).Source)) 'usr\bin\openssl.exe' }
if (-not (Test-Path $openssl)) { throw "openssl not found (it ships with Git for Windows at $openssl)" }

Step 'Sign in to GitHub (browser opens once)'
if ((Probe gh auth status) -ne 0) {
  Write-Host 'Copy the one-time code below into the GitHub page that opens.' -ForegroundColor Yellow
  Run cmd /c 'echo.| gh auth login --web --git-protocol https --scopes repo,workflow,write:packages'
}
$me = (& { $ErrorActionPreference = 'Continue'; gh api user --jq .login }).Trim()
Write-Host "signed in as $me"

Step "Repository $me/$Repo"
if ((Probe gh repo view "$me/$Repo") -ne 0) {
  Run gh repo create $Repo --public --description 'Kenai OS: couch-first Bazzite build (Gaming Mode, NVIDIA, Secure Boot, one-tap Windows switch)'
}
# An older Kenai OS (e.g. the Nov 2026 upload) lives here if the repo has commits but not this build's
# certmule tool. That build gets replaced: old code saved to branch 'old-build', old signing key replaced.
$hasCommits = (Probe gh api "repos/$me/$Repo/commits?per_page=1") -eq 0
$legacy = $hasCommits -and ((Probe gh api "repos/$me/$Repo/contents/tools/build-certmule.sh") -ne 0)
# Public = free CI minutes and the installer can pull the image without a login. No secrets are in the code.
if ((& { $ErrorActionPreference = 'Continue'; gh repo view "$me/$Repo" --json visibility --jq .visibility }) -ne 'PUBLIC') {
  Run gh repo edit "$me/$Repo" --visibility public --accept-visibility-change-consequences
}
if ($legacy) { Write-Host 'Found an older Kenai OS in this repo: it will be saved to branch old-build and replaced.' -ForegroundColor Yellow }

Step 'Keys (made here, private halves go only to GitHub secrets)'
$env:MSYS_NO_PATHCONV = '1'   # stops Git's openssl turning /CN=... into a Windows path
New-Item -ItemType Directory -Force keys | Out-Null
$secrets = (& { $ErrorActionPreference = 'Continue'; gh secret list -R "$me/$Repo" --json name --jq '.[].name' }) -split "`n"
if ($legacy) { Remove-Item -Force cosign.pub, cosign.key -ErrorAction SilentlyContinue }   # old key: its public half isn't here
if ($legacy -or $secrets -notcontains 'SIGNING_SECRET') {
  if (-not (Test-Path cosign.pub)) {
    $cos = (Get-Command cosign).Source; if (-not $cos) { $cos = (Get-Alias cosign).Definition }
    # BlueBuild needs an EMPTY key password. On Windows an empty env var can't be set from PowerShell
    # (it deletes it), and cosign reads the console directly, so start it with an explicit
    # COSIGN_PASSWORD="" in its own environment block and a closed stdin: no prompt either way.
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $cos; $psi.Arguments = 'generate-key-pair'; $psi.WorkingDirectory = $PSScriptRoot
    $psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.EnvironmentVariables['COSIGN_PASSWORD'] = ''
    $p = [System.Diagnostics.Process]::Start($psi); $p.StandardInput.Close()
    $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEnd(); $p.WaitForExit()
    Write-Host $out.Result; Write-Host $err
    if ($p.ExitCode -ne 0 -or -not (Test-Path cosign.key)) { throw "cosign generate-key-pair failed ($($p.ExitCode))" }
  }
  Run gh secret set SIGNING_SECRET -R "$me/$Repo" --body (Get-Content cosign.key -Raw)
} else { Write-Host 'SIGNING_SECRET already set: keeping it' }
if ($secrets -notcontains 'KENAI_DB_KEY') {
  if (-not (Test-Path keys\kenai_db.crt)) {
    Run $openssl req -new -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 -subj '/CN=Kenai OS Secure Boot DB/' -keyout kenai_db.key -out keys\kenai_db.crt
    Run $openssl x509 -in keys\kenai_db.crt -outform DER -out keys\kenai_db.der
  }
  Run gh secret set KENAI_DB_KEY -R "$me/$Repo" --body (Get-Content kenai_db.key -Raw)
} else { Write-Host 'KENAI_DB_KEY already set: keeping it' }
Remove-Item -Force cosign.key, kenai_db.key -ErrorAction SilentlyContinue   # private halves: gone from this PC
foreach ($f in 'cosign.pub', 'keys\kenai_db.crt', 'keys\kenai_db.der') {
  if (-not (Test-Path $f)) { throw "$f missing. If the secret was set on another PC, copy its public file here first." }
}

Step 'BIOS USB files -> Desktop\Kenai-BIOS-keys'
$usb = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Kenai-BIOS-keys'
New-Item -ItemType Directory -Force $usb | Out-Null
Copy-Item -Force keys\kenai_db.der $usb
Invoke-WebRequest -UseBasicParsing 'https://github.com/ublue-os/bazzite/raw/refs/heads/main/secure_boot.der' -OutFile (Join-Path $usb 'secure_boot.der')

Step 'Push'
if (-not (Test-Path .git)) { Run git init -b main }
$name = (& { $ErrorActionPreference = 'Continue'; gh api user --jq '.name // .login' }).Trim()
Run git config user.name $name
Run git config user.email "$me@users.noreply.github.com"
if ((Probe git remote get-url origin) -ne 0) { Run git remote add origin "https://github.com/$me/$Repo.git" }
Run gh auth setup-git
Run git add -A
if ((Probe git diff --cached --quiet) -ne 0) { Run git commit -m 'Kenai OS' }
if ($legacy) {
  if ((Probe git fetch origin main) -eq 0) { Run git push origin 'FETCH_HEAD:refs/heads/old-build' }   # keep the old code
  Run git push -u --force origin main
} elseif ((Probe git push -u origin main) -ne 0) { throw "push rejected: github.com/$me/$Repo has different history. Tell Claude; don't force it." }

Step 'First build'
# The push itself starts the build (build.yml runs on push), so nothing else to trigger here.
Write-Host @"

Done.
  Repo:    https://github.com/$me/$Repo
  Build:   https://github.com/$me/$Repo/actions   (about 30-60 min; send Claude any red job)
  BIOS:    copy the 2 files in $usb to a FAT32 USB stick for the BIOS step
After the first build is green: Packages > kenai-os > Package settings > Change visibility > Public,
then run the workflow again with 'Also build the Kenai OS installer ISO' ticked.
"@ -ForegroundColor Green
