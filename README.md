# Kenai OS

Couch-first Linux for KENAI (RTX 4080 Super · ASUS B850 MAX GAMING WIFI W), dual-booting with Windows 11.

| Need | How Kenai OS does it |
|---|---|
| Couch playable | Boots into Steam Gaming Mode, which runs entirely on a controller |
| Boots into SteamOS | The `bazzite-deck-nvidia` base is the SteamOS Gaming Mode session (gamescope + Steam) |
| Optional Desktop | Steam ▸ Power ▸ **Switch to Desktop** (KDE Plasma). A "Return to Gaming Mode" icon sits on the desktop |
| NVIDIA built in, **zero arrow keys** | The NVIDIA drivers are prebuilt into the image. You never see the MokManager screen (details below). BIOS steps are mouse-only, and GRUB and MokManager time out on their own |
| Secure Boot stays ON | Secure Boot is never switched off, not even for one step |
| Next-boot switch | **Boot to Windows** tile in Steam and the app menu, **Boot to Kenai OS** shortcut in Windows. Whichever OS you're in stays the default |

---

## Secure Boot without arrow keys

Last time, the NVIDIA drivers were blocked because their key has to be approved on the blue **MokManager** screen, and that screen only takes arrow keys. Kenai skips that screen entirely:

1. You add two certificates to the ASUS BIOS **db** using the **mouse**:
   - Universal Blue's key, so the Linux kernel can boot
   - your own Kenai key
2. The image ships `shim_certificate.efi` (built with rhboot/certmule). It holds Universal Blue's driver-signing certificate and is signed with your Kenai key.
3. At boot, shim (Linux's Secure Boot loader, version 15.6 or newer) checks that file against db. If it passes, shim adds the certificates to the trusted key list. The kernel then trusts the NVIDIA modules. There's no MokManager screen, password, or keypress involved.

`kenai-certmule.service` copies that file onto the Linux boot partition on first boot. It then reboots once by itself, and the NVIDIA driver loads from that boot on.

---

## Install (once)

### 0. Put it on GitHub (one command)
1. Unzip `kenai-os.zip`. In that folder, right-click ▸ **Open in Terminal** (PowerShell) and run:
   ```powershell
   Set-ExecutionPolicy -Scope Process Bypass; .\setup-github.ps1
   ```
2. A browser opens once to sign in to GitHub. If cosign asks for a password, press **Enter** twice and leave it empty.

The script does the rest:
- installs Git, GitHub CLI and cosign if they're missing
- uses your `github.com/<you>/kenaios` repo (creates it if missing) and makes it **public**, which gets free CI minutes. No secrets are in the code. Anything already in it is saved to branch `old-build`, then replaced.
- makes both keys **on your PC** and stores the private halves only as encrypted GitHub secrets (`SIGNING_SECRET`, `KENAI_DB_KEY`), then deletes them from your PC
- commits the public halves, pushes, and starts the first build
- puts the two BIOS key files in **Desktop ▸ Kenai-BIOS-keys**

3. When the first build is green: GitHub ▸ your profile ▸ **Packages ▸ kenai-os ▸ Package settings ▸ Change visibility ▸ Public**. Then go to **Actions ▸ build kenai-os ▸ Run workflow** again with **Also build the Kenai OS installer ISO** ticked.

<details><summary>Manual route (instead of the script)</summary>

Run `bash tools/make-keys.sh` and `cosign generate-key-pair`. Add the secrets `KENAI_DB_KEY` and `SIGNING_SECRET`. Commit `keys/` and `cosign.pub`, push, then run the workflow.
</details>

### 1. Windows prep
In **Admin PowerShell**, inside the `windows/` folder, run:
```powershell
Set-ExecutionPolicy -Scope Process Bypass; .\install-windows.ps1
```
This turns off Fast Startup and adds the **Boot to Kenai OS** shortcut and scheduled tasks. Also have your BitLocker recovery key handy (aka.ms/myrecoverykey). Changing the BIOS key list can make Windows ask for it once. It's all digits, so no arrow keys needed.

### 2. Put the keys in the BIOS (mouse only)
1. Copy the two files in **Desktop ▸ Kenai-BIOS-keys** to a FAT32 USB stick. That's `kenai_db.der` and `secure_boot.der`, and the setup script put both there.
2. Reboot and press **Del** to open the BIOS. Click **Advanced Mode** at the bottom (same as F7), then click **Boot ▸ Secure Boot ▸ Key Management**.
3. Click **Authorized Signatures (db) ▸ Append**, pick the USB, then pick `secure_boot.der`. If it asks for a format, choose *Public Key Certificate*.
4. Do the same **Append** for `kenai_db.der`.
5. Leave Secure Boot **Enabled**.
6. **Take a photo of the db key list** before saving and send it to Claude to check. A missing key here is the most likely reason the NVIDIA step would fail, and with no arrow keys there's no fallback, so it's worth checking first.
7. Click **Exit ▸ Save Changes & Reset**.

> Use **Append**, never "Set" or "Delete". Append keeps Microsoft's keys, so Windows keeps booting.

### 2b. Dress rehearsal: prove the NVIDIA key works BEFORE installing (no risk)
GitHub has already booted this exact chain in a Secure Boot virtual machine. The **NVIDIA key rehearsal** job must pass (and a control run without your key must FAIL) before any ISO is built. This step repeats that test on *your* PC, with the keys you just added.

1. From the same GitHub run, download the **kenai-rehearsal** artifact. Flash `kenai-rehearsal.img` to a USB stick with Rufus (DD mode) or balenaEtcher.
2. Boot it from the BIOS **Boot Menu** (mouse). There's nothing to press. In about 20 s it shows a big result:
   - **PASS**: your board trusts the NVIDIA driver with Secure Boot on. Install with confidence.
   - **FAIL**: **don't install.** Photograph the screen and send it to Claude. The *Why:* line says which step failed. Nothing on your PC was changed.
   - A **red "Verification failed"** screen from shim means Universal Blue's key isn't in the BIOS db. Press Enter, then redo step 2.
3. Hold the power button to turn off and remove the stick.

The rehearsal installs nothing and writes to no disk. It loads the real NVIDIA driver from your Kenai image and checks that the kernel accepts its signature, which is exactly what failed last time.

### 3. Install Kenai OS
1. Flash the Kenai ISO with Rufus (DD mode). Boot it from the ASUS boot menu: click **Boot Menu** at the bottom of the BIOS's EZ Mode screen (same as F8), then click the USB stick.
2. Don't press anything at GRUB. It boots the default entry by itself.
3. The installer is all mouse. Install to a **different drive than Windows**.
4. If the installer offers a Secure Boot/MOK password, leave it blank.
5. If a blue screen ever appears anyway, don't touch it. It times out and continues booting.

The first boot **reboots once by itself**, which installs the NVIDIA trust certificate. After that you land in Gaming Mode on the NVIDIA driver.

*ISO job failed?* Install the stock **Bazzite** ISO instead (Desktop/HTPC ▸ NVIDIA ▸ Steam Gaming Mode). Then open Desktop ▸ Konsole and run:
```bash
rpm-ostree rebase ostree-unverified-registry:ghcr.io/<your-github>/kenai-os:latest && systemctl reboot
```

### 4. Verify (Desktop ▸ Konsole, letters only)
```bash
mokutil --sb-state                    # SecureBoot enabled
nvidia-smi                            # RTX 4080 SUPER
kenai-switch status                   # 'NVIDIA key: ok' = trusted without MokManager
kenai-switch status                   # both Linux + Windows entries found
```
Then switch to the signed image (one time):
```bash
rpm-ostree rebase ostree-image-signed:docker://ghcr.io/<your-github>/kenai-os:latest && systemctl reboot
```
Open Desktop Mode once, and the **Boot to Windows** tile adds itself to your Steam library.

---

## Safety net (no arrow keys anywhere)

| Layer | What it does |
|---|---|
| **Gated updates** | Every build publishes only to `:testing`. CI then boots it in a Secure Boot virtual machine with the real NVIDIA driver, runs a must-FAIL control, and runs the Windows tests on real Windows. Only if all of those pass is it copied to `:latest`, the tag your PC updates from. A broken Bazzite day never reaches you. |
| **Health check** | About 4 minutes after each boot, Kenai checks that the NVIDIA driver loaded and that Gaming Mode (or Desktop) started. If so, it **pins** this version as known-good, so a working version is always kept. |
| **Auto-undo** | If the same version fails that check on **2 boots**, Kenai rolls back to the previous version and restarts by itself. The GRUB menu and arrow keys aren't needed. It never loops: with nothing to go back to, it only warns. |
| **Undo Last Update tile** | Your manual way back: amber confirm screen, **A** restarts into the previous version, **B** cancels. Games, saves and settings aren't touched. |
| **TV warnings** | If NVIDIA trust breaks or an update was undone, a full-screen notice says so once, in plain words. **A** opens Kenai Assistant (which already sees the same status), **B** dismisses it. |
| **Bootloader updates** | Fedora's `bootloader-update.service` keeps shim and GRUB current automatically. That protects against a Windows update revoking an old Linux bootloader. |

### Prove the Windows half today (before Kenai is even installed)
After `install-windows.ps1`, open an **Admin PowerShell** in `C:\ProgramData\Kenai` and run:
```powershell
Set-ExecutionPolicy -Scope Process Bypass; .\kenai-selftest.ps1
```
It's read-only and never restarts. It checks the installed files, both scheduled tasks, Fast Startup, Secure Boot, and your real firmware boot order. Then it asks you to press **A** on the controller and shows the real confirm screen twice in **dry-run** mode (press A, then B). A report lands on your Desktop as `Kenai-SelfTest.txt`. Run it again after installing Kenai to also confirm it finds the Kenai boot entry.

## Kenai Assistant (Claude · Grok · Gemini)

A couch chat for help with your PC. Find it as the **Kenai Assistant** tile in Steam or in the app menu.

**One-time setup** (Desktop Mode ▸ Konsole, any keyboard):
```bash
kenai-ai setup      # paste your Anthropic, xAI and Gemini API keys; pick a default
```
Keys are saved in `~/.config/kenai/ai.env`, readable only by you. Models default to `claude-sonnet-5-5`, `grok-4.7` and `gemini-3.8-flash`. To change one, add a line like `CLAUDE_MODEL=claude-opus-5-5` to that file.

| Button | Does |
|---|---|
| **A** | Send what you typed. On a "Run this command?" card: **run it** |
| **B** | Close. On the card: **skip** (nothing runs) |
| **X** | Talk: press, speak, press again. Speech is transcribed by Gemini |
| **Y** | Jump to the text box. Steam + X opens the on-screen keyboard |
| **LB / RB** | Switch between Claude, Grok and Gemini |

**What it can and can't do:**
- It reads Kenai's status, including the NVIDIA key, GPU, recent errors, OS image and disk space, so it can troubleshoot.
- It can **propose one command at a time**. Nothing runs until you press **A**, and it runs as you, without admin rights.
- Some commands are **blocked even if you press A**: anything touching disks, boot entries, Secure Boot keys or the OS image, `sudo`, deleting system or home folders, piping downloads into a shell, and shutting down or rebooting.
- It only sends anything to the AI company when you ask a question. Your system status goes along with each question so it can help.
- API use is billed per request by each provider. App subscriptions (Claude Pro, SuperGrok, Gemini Advanced) don't include API access.

## Games: one rule for everything (4K 60 Hz TV)

Every game is **capped at 60 fps** (`/usr/lib/environment.d/60-kenai-fps.conf`). In Gaming Mode, gamescope already syncs to the TV, so there's no tearing and no in-game V-Sync to set.

In any game's graphics menu:
- Pick the **highest preset** that holds 60 in busy scenes.
- Set **DLSS to Quality**. Drop to **Balanced** if it dips.
- Leave **frame generation off**. Without VRR, it feels laggy at 60.

To uncap one game, put this in its Steam launch options: `DXVK_FRAME_RATE=0 VKD3D_FRAME_RATE=0 %command%`

**Heavy DirectX 12 games** (Cyberpunk, Black Myth, Witcher 3 with ray tracing, Spider-Man 2) run 15-30% slower on Kenai with NVIDIA. Play those on Windows. There, set **Max Frame Rate 60** once in the NVIDIA app (Global settings).

## Daily use

| You're in | Do | Result |
|---|---|---|
| Kenai (Gaming Mode) | Just power off | Boots Kenai again |
| Kenai | Launch the **Boot to Windows** tile | Reboots to Windows. Windows is the default from now on |
| Windows | Just shut down | Boots Windows again |
| Windows | Run **Boot to Kenai OS** (Desktop, Start menu, or in Big Picture as a non-Steam game pointing to `C:\ProgramData\Kenai\Boot-to-Kenai.cmd`) | Reboots to Kenai. Kenai is the default from now on |

**Why it stays put:** every time an OS boots, it puts itself first in the UEFI boot order. On Linux that's `kenai-claim-boot.service`; on Windows it's the `\Kenai\ClaimWindows` task. The switch tiles put the *other* OS first, set a one-shot next boot, and restart. If a BIOS reset or a Windows Update reshuffles the order, the next boot fixes it.

## Files
```
recipes/recipe.yml                              image definition (base: bazzite-deck-nvidia)
files/system/usr/bin/kenai-switch               the "app" (CLI behind the tile)
files/system/usr/libexec/kenai/kenai-bootctl    root helper: edits BootOrder/BootNext
files/system/usr/libexec/kenai/kenai-certmule-install   arrow-free NVIDIA Secure Boot trust
files/system/usr/lib/systemd/system/kenai-certmule.service
files/system/usr/lib/systemd/system/kenai-claim-boot.service   sticky Linux default
files/system/usr/share/applications/kenai-boot-windows.desktop  tile / menu entry
files/system/etc/polkit-1/rules.d/49-kenai-bootctl.rules        no password, helper only
files/system/etc/xdg/autostart/kenai-steam-tile.desktop         auto-adds Steam tile
files/system/etc/kenai/boot.conf                boot-entry name matching
tools/make-keys.sh                              your Kenai db key
tools/build-certmule.sh                         CI: builds + signs shim_certificate.efi
windows/install-windows.ps1 + kenai-switch.ps1  Windows side
install-local.sh                                test the boot switch on stock Bazzite (no certmule)
files/system/usr/lib/environment.d/60-kenai-fps.conf   60 fps cap for every game
files/system/usr/libexec/kenai/kenai-ai         Kenai Assistant (Claude/Grok/Gemini, voice, A-to-run)
files/system/usr/share/kenai/assistant.qml       its couch screen
tools/build-rehearsal.sh + tools/rehearsal/init  NVIDIA key rehearsal USB
tools/test-rehearsal-qemu.sh                     CI: boots it under Secure Boot (PASS + control FAIL)
files/system/usr/libexec/kenai/kenai-health      boot health check, known-good pin, auto-undo
files/system/usr/libexec/kenai/kenai-notice      TV warnings (once each)
files/system/usr/share/applications/kenai-undo-update.desktop   Undo Last Update tile
windows/kenai-selftest.ps1                       prove the Windows switch on your PC (read-only)
tests/windows/                                   Windows tests (CI, real Windows)
tests/                                          all mocked test suites (run each)
```
