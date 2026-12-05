# setup-github.ps1: put Kenai OS on GitHub in one go, from your Windows PC.
#
#   1. Unzip kenai-os.zip, open PowerShell in that folder, run:
#        Set-ExecutionPolicy -Scope Process Bypass; .\setup-github.ps1
#   2. A browser opens once to sign in to GitHub. That's the only thing to click.
#
# What it does:
#   - installs Git, GitHub CLI and cosign if missing (winget)
#   - creates github.com/<you>/kenai-os (public = free CI minutes; no secrets in the code)
#   - makes your two keys ON THIS PC: image-signing (cosign) + Kenai Secure Boot (openssl)
#   - stores both private keys as encrypted GitHub secrets, then DELETES them here
#   - commits the public halves, pushes everything, starts the first build
#   - puts the files for your BIOS USB stick in Desktop\Kenai-BIOS-keys
# Safe to re-run: existing repo/secrets/keys are reused, never overwritten blindly.
param([string]$Repo = 'kenai-os')
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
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
Need git Git.Git; Need gh GitHub.cli; Need cosign Sigstore.Cosign
$openssl = (Get-Command openssl -ErrorAction SilentlyContinue).Source
if (-not $openssl) { $openssl = Join-Path (Split-Path (Split-Path (Get-Command git).Source)) 'usr\bin\openssl.exe' }
if (-not (Test-Path $openssl)) { throw "openssl not found (it ships with Git for Windows at $openssl)" }

Step 'Sign in to GitHub (browser opens once)'
if ((Probe gh auth status) -ne 0) { Run gh auth login --web --git-protocol https --scopes 'repo,workflow,write:packages' }
$me = (& { $ErrorActionPreference = 'Continue'; gh api user --jq .login }).Trim()
Write-Host "signed in as $me"

Step "Repository $me/$Repo"
if ((Probe gh repo view "$me/$Repo") -ne 0) {
  Run gh repo create $Repo --public --description 'Kenai OS: couch-first Bazzite build (Gaming Mode, NVIDIA, Secure Boot, one-tap Windows switch)'
}

Step 'Keys (made here, private halves go only to GitHub secrets)'
$env:MSYS_NO_PATHCONV = '1'   # stops Git's openssl turning /CN=... into a Windows path
New-Item -ItemType Directory -Force keys | Out-Null
$secrets = (& { $ErrorActionPreference = 'Continue'; gh secret list -R "$me/$Repo" --json name --jq '.[].name' }) -split "`n"
if ($secrets -notcontains 'SIGNING_SECRET') {
  if (-not (Test-Path cosign.pub)) {
    # BlueBuild expects NO password. (Setting an env var to '' deletes it on Windows, so cosign may still ask.)
    Write-Host 'If cosign asks for a password: just press Enter, twice. Leave it empty.' -ForegroundColor Yellow
    Run cosign generate-key-pair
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
if ((Probe git push -u origin main) -ne 0) { throw "push rejected: github.com/$me/$Repo already has different history. Tell Claude; don't force it." }

Step 'First build'
Start-Sleep -Seconds 5
Run gh workflow run build.yml -R "$me/$Repo"
Write-Host @"

Done.
  Repo:    https://github.com/$me/$Repo
  Build:   https://github.com/$me/$Repo/actions   (about 30-60 min; send Claude any red job)
  BIOS:    copy the 2 files in $usb to a FAT32 USB stick for the BIOS step
After the first build is green: Packages > kenai-os > Package settings > Change visibility > Public,
then run the workflow again with 'Also build the Kenai OS installer ISO' ticked.
"@ -ForegroundColor Green
