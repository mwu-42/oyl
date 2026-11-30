# Oyl usage, for Windows: reads Claude Code's chats on this PC and sends Oyl, on your Mac, just the
# numbers of each reply in the last 30 days (when, which model, how many tokens of each kind; never
# a word of what was said, nor a folder's name), over your tailnet, every 5 minutes, hidden; and
# this PC's stats (processor, memory, battery, and an NVIDIA card's use, temperature and memory)
# every 30 seconds, every 5 while the Mac's Computer page is up.
#
#   Set up:    powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\Downloads\oyl-usage.ps1" -Install
#   Take out:  powershell -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Oyl\oyl-usage.ps1" -Uninstall
#   Try it:    ... -DryRun   (writes what it would send to sending.json beside it, and sends nothing)
#   Screen off: ... -ScreenOff (as the "Screen off" shortcut it puts on the desktop does, and as Oyl
#              asks from the Mac's PC page)
#
# It never wakes the PC or its screen: its task isn't set to wake the computer, and nothing it does
# counts as you using it. (RustDesk does wake the screen, to show it.)
#
# Windows PowerShell 5.1 (as Windows has it). What it's seen is kept in %LOCALAPPDATA%\Oyl, so each
# time it reads only what's new; each sending carries all 30 days, so a Mac that slept catches up.
# Its log: %LOCALAPPDATA%\Oyl\oyl-usage.log.

param(
    [switch]$Install,
    [switch]$Uninstall,
    [switch]$DryRun,
    [switch]$ScreenOff,
    [string]$ProjectsFolder = ''
)

$ErrorActionPreference = 'Stop'

# Filled in by Oyl as it's sent to this PC.
$OylAddress = '__OYL_ADDRESS__'
$OylCode = '__OYL_CODE__'
$OylPort = 47681
$Device = 'PC'
$Account = 'personal'
$KeepDays = 31

$Here = Join-Path $env:LOCALAPPDATA 'Oyl'
$TaskName = 'Oyl usage'
$RepliesFile = Join-Path $Here 'replies.tsv'
$OffsetsFile = Join-Path $Here 'offsets.tsv'
$LogFile = Join-Path $Here 'oyl-usage.log'

function Write-Log([string]$Text) {
    New-Item -ItemType Directory -Force -Path $Here | Out-Null
    $line = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $Text
    $kept = @()
    if (Test-Path $LogFile) { $kept = @(Get-Content -Path $LogFile -Tail 199) }
    Set-Content -Path $LogFile -Encoding UTF8 -Value ($kept + $line)
}

# Where Claude Code keeps its chats here.
function Get-ProjectsFolder {
    if ($ProjectsFolder) { return $ProjectsFolder }
    $config = $env:CLAUDE_CONFIG_DIR
    if (-not $config) { $config = Join-Path $env:USERPROFILE '.claude' }
    return (Join-Path $config 'projects')
}

function Install-OylUsage {
    New-Item -ItemType Directory -Force -Path $Here | Out-Null
    $target = Join-Path $Here 'oyl-usage.ps1'
    if ($PSCommandPath -ne $target) { Copy-Item -Force -Path $PSCommandPath -Destination $target }
    # Sent over the network, it's marked as from the internet: not any more.
    Unblock-File -Path $target
    # A hidden launcher, so no window flashes up every few minutes.
    $launcher = Join-Path $Here 'oyl-usage.vbs'
    $command = 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $target + '"'
    # (It waits for the script, so the task's still running while it is, and isn't started twice.)
    Set-Content -Path $launcher -Encoding ASCII -Value ('CreateObject("WScript.Shell").Run "' + $command.Replace('"', '""') + '", 0, True')
    try {
        $action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument ('"' + $launcher + '"')
        $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5)
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
            -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Force `
            -Description "Sends this PC's Claude Code usage (numbers only) to Oyl on your Mac, over Tailscale." | Out-Null
    } catch {
        # Without the cmdlets' leave: Windows' own command.
        schtasks.exe /Create /SC MINUTE /MO 5 /TN $TaskName /TR ('wscript.exe "' + $launcher + '"') /F | Out-Null
    }
    # A "Screen off" shortcut on the desktop, through a hidden launcher of its own.
    $offLauncher = Join-Path $Here 'screen-off.vbs'
    $offCommand = 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $target + '" -ScreenOff'
    Set-Content -Path $offLauncher -Encoding ASCII -Value ('CreateObject("WScript.Shell").Run "' + $offCommand.Replace('"', '""') + '", 0, False')
    try {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Screen off.lnk'))
        $shortcut.TargetPath = 'wscript.exe'
        $shortcut.Arguments = '"' + $offLauncher + '"'
        $shortcut.IconLocation = 'imageres.dll,-109'
        $shortcut.Description = "Turn the screen off (Oyl's)"
        $shortcut.Save()
    } catch {}
    Write-Host "Set up: it sends every 5 minutes while you're signed in. Sending once now..."
    & $target
    Write-Host "Done. Its log: $LogFile"
}

function Uninstall-OylUsage {
    try { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction Stop } catch { schtasks.exe /Delete /TN $TaskName /F 2>$null | Out-Null }
    if (Test-Path $Here) { Remove-Item -Recurse -Force -Path $Here }
    $shortcut = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Screen off.lnk'
    if (Test-Path $shortcut) { Remove-Item -Force -Path $shortcut }
    Write-Host 'Taken out: nothing is sent any more, and what it kept is gone.'
}

# Seconds since 1970, of a timestamp as Claude Code writes it ("2026-11-29T18:04:12.345Z").
function Get-Epoch($Stamp) {
    if ($Stamp -is [datetime]) { return [int64]([DateTimeOffset]$Stamp).ToUnixTimeSeconds() }
    $parsed = [DateTimeOffset]::Parse([string]$Stamp, [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::AssumeUniversal)
    return [int64]$parsed.ToUnixTimeSeconds()
}

function Get-Number($Value) {
    if ($null -eq $Value) { return 0 }
    return [int64]$Value
}

# One line of a chat, if it's a reply with usage: its key, and its numbers.
function Read-Reply([string]$Line) {
    if (-not $Line.Contains('"usage"') -or -not $Line.Contains('"assistant"')) { return $null }
    try { $entry = $Line | ConvertFrom-Json } catch { return $null }
    if ($entry.type -ne 'assistant' -or $null -eq $entry.message -or $null -eq $entry.message.usage) { return $null }
    $usage = $entry.message.usage
    # (Not $input: PowerShell keeps that name for itself.)
    $inTokens = Get-Number $usage.input_tokens
    $outTokens = Get-Number $usage.output_tokens
    $writes = Get-Number $usage.cache_creation_input_tokens
    $reads = Get-Number $usage.cache_read_input_tokens
    if ($inTokens + $outTokens + $writes + $reads -le 0) { return $null }
    $hour = 0
    if ($null -ne $usage.cache_creation) { $hour = [Math]::Min((Get-Number $usage.cache_creation.ephemeral_1h_input_tokens), $writes) }
    $fast = 0
    if ($usage.speed -eq 'fast') { $fast = 1 }
    $searches = 0
    if ($null -ne $usage.server_tool_use) { $searches = Get-Number $usage.server_tool_use.web_search_requests }
    $model = [string]$entry.message.model
    if (-not $model) { $model = 'unknown' }
    $key = [string]$entry.message.id + ' ' + [string]$entry.requestId
    try { $time = Get-Epoch $entry.timestamp } catch { return $null }
    return @{ Key = $key; Row = @($time, $model, $inTokens, $outTokens, $writes, $hour, $reads, $fast, $searches) }
}

function Send-Usage {
    New-Item -ItemType Directory -Force -Path $Here | Out-Null
    $cutoff = [DateTimeOffset]::UtcNow.AddDays(-$KeepDays).ToUnixTimeSeconds()

    # What's been seen: each reply by its key (a reply's written again as it streams in: the
    # first counts, as on the Mac), and how far into each chat it's read.
    $replies = @{}
    if (Test-Path $RepliesFile) {
        foreach ($line in [IO.File]::ReadAllLines($RepliesFile)) {
            $parts = $line.Split("`t")
            if ($parts.Count -eq 10 -and [int64]$parts[1] -ge $cutoff) { $replies[$parts[0]] = $parts[1..9] }
        }
    }
    $offsets = @{}
    if (Test-Path $OffsetsFile) {
        foreach ($line in [IO.File]::ReadAllLines($OffsetsFile)) {
            $parts = $line.Split("`t")
            if ($parts.Count -eq 2) { $offsets[$parts[1]] = [int64]$parts[0] }
        }
    }

    $folder = Get-ProjectsFolder
    $seenFiles = @{}
    if (Test-Path $folder) {
        $oldest = (Get-Date).AddDays(-$KeepDays)
        foreach ($file in Get-ChildItem -Path $folder -Recurse -File -Filter '*.jsonl' -ErrorAction SilentlyContinue) {
            $path = $file.FullName
            $offset = 0
            if ($offsets.ContainsKey($path)) { $offset = $offsets[$path] }
            # Shrunk, or put in another's place: from the start again.
            if ($offset -gt $file.Length) { $offset = 0 }
            # One left alone since before the days kept has nothing that counts.
            if (-not $offsets.ContainsKey($path) -and $file.LastWriteTime -lt $oldest) { $offset = $file.Length }
            if ($file.Length -gt $offset) {
                $stream = $null
                try {
                    # Claude Code may be writing it: read alongside.
                    $stream = New-Object IO.FileStream($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete')
                    [void]$stream.Seek($offset, [IO.SeekOrigin]::Begin)
                    $count = [int]($file.Length - $offset)
                    $bytes = New-Object byte[] $count
                    $got = 0
                    while ($got -lt $count) {
                        $n = $stream.Read($bytes, $got, $count - $got)
                        if ($n -le 0) { break }
                        $got += $n
                    }
                    # Whole lines only: one still being written is left for next time.
                    $last = -1
                    if ($got -gt 0) { $last = [Array]::LastIndexOf($bytes, [byte]10, $got - 1) }
                    if ($last -ge 0) {
                        $text = [Text.Encoding]::UTF8.GetString($bytes, 0, $last + 1)
                        foreach ($line in $text.Split("`n")) {
                            $reply = Read-Reply $line
                            if ($null -ne $reply -and $reply.Row[0] -ge $cutoff -and -not $replies.ContainsKey($reply.Key)) {
                                $replies[$reply.Key] = @($reply.Row | ForEach-Object { [string]$_ })
                            }
                        }
                        $offset += $last + 1
                    }
                } catch {
                    Write-Log ("Couldn't read a chat: " + $_.Exception.Message)
                } finally {
                    if ($null -ne $stream) { $stream.Dispose() }
                }
            }
            $seenFiles[$path] = $offset
        }
    }

    # Kept for next time (written whole, then put in place).
    $replyLines = New-Object Collections.Generic.List[string]
    foreach ($key in $replies.Keys) { $replyLines.Add($key.Replace("`t", ' ') + "`t" + ($replies[$key] -join "`t")) }
    [IO.File]::WriteAllLines($RepliesFile + '.new', $replyLines)
    Move-Item -Force -Path ($RepliesFile + '.new') -Destination $RepliesFile
    $offsetLines = New-Object Collections.Generic.List[string]
    foreach ($path in $seenFiles.Keys) { $offsetLines.Add([string]$seenFiles[$path] + "`t" + $path) }
    [IO.File]::WriteAllLines($OffsetsFile + '.new', $offsetLines)
    Move-Item -Force -Path ($OffsetsFile + '.new') -Destination $OffsetsFile

    # What's sent: {"device", "account", "models": [...], "rows": [[seconds, model's place, input,
    # output, cache writes, of them kept an hour, cache reads, fast, web searches], ...]}.
    $models = New-Object Collections.Generic.List[string]
    $places = @{}
    $body = New-Object Text.StringBuilder
    [void]$body.Append('{"device":"' + $Device + '","account":"' + $Account + '","rows":[')
    $first = $true
    foreach ($row in $replies.Values) {
        $model = $row[1]
        if (-not $places.ContainsKey($model)) { $places[$model] = $models.Count; $models.Add($model) }
        if (-not $first) { [void]$body.Append(',') }
        $first = $false
        [void]$body.Append('[' + $row[0] + ',' + $places[$model] + ',' + $row[2] + ',' + $row[3] + ',' + $row[4] + ',' +
            $row[5] + ',' + $row[6] + ',' + $row[7] + ',' + $row[8] + ']')
    }
    [void]$body.Append('],"models":[')
    for ($i = 0; $i -lt $models.Count; $i++) {
        if ($i -gt 0) { [void]$body.Append(',') }
        [void]$body.Append('"' + $models[$i].Replace('\', '\\').Replace('"', '\"') + '"')
    }
    [void]$body.Append(']}')
    $json = $body.ToString()

    if ($DryRun) {
        $out = Join-Path $Here 'sending.json'
        [IO.File]::WriteAllText($out, $json)
        Write-Host ("Would send " + $replies.Count + " replies; written to " + $out)
        return
    }
    try {
        $uri = 'http://' + $OylAddress + ':' + $OylPort + '/usage'
        Invoke-WebRequest -UseBasicParsing -Method Post -Uri $uri -Headers @{ 'X-Oyl-Code' = $OylCode } `
            -ContentType 'application/json' -Body ([Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec 30 | Out-Null
        Write-Log ("Sent " + $replies.Count + " replies")
    } catch {
        # The Mac's asleep, or away: next time.
        Write-Log ("Couldn't send: " + $_.Exception.Message)
    }
}

# The screen off now, as Windows does it itself after a while idle (a key or the mouse wakes it).
# Posted, not sent, so a window that's stopped answering can't hold it up.
function Set-ScreenOff {
    if (-not ('OylScreen' -as [type])) {
        Add-Type -TypeDefinition ('using System; using System.Runtime.InteropServices; public static class OylScreen { ' +
            '[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l); }')
    }
    # To every window: the system command, "monitor power", 2 (off).
    [void][OylScreen]::PostMessage([IntPtr]0xFFFF, 0x0112, [IntPtr]0xF170, [IntPtr]2)
    Write-Log 'Screen turned off'
}

function Get-Json([string]$Text) { return '"' + $Text.Replace('\', '\\').Replace('"', '\"') + '"' }

# This PC's stats, as JSON: nothing that needs an administrator, and nothing named in Windows'
# own language (its performance counters are).
function Get-Stats {
    $json = New-Object Text.StringBuilder
    [void]$json.Append('{"device":"' + $Device + '"')
    try {
        $load = (Get-CimInstance -ClassName Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average
        if ($null -ne $load) { [void]$json.Append(',"cpu":' + [int][Math]::Round($load)) }
    } catch {}
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem
        $total = [int64]$os.TotalVisibleMemorySize * 1024
        $free = [int64]$os.FreePhysicalMemory * 1024
        if ($total -gt 0) { [void]$json.Append(',"memUsed":' + ($total - $free) + ',"memTotal":' + $total) }
    } catch {}
    try {
        $battery = Get-CimInstance -ClassName Win32_Battery | Select-Object -First 1
        if ($null -ne $battery -and $null -ne $battery.EstimatedChargeRemaining) {
            # 1 is on its battery; anything else, on power.
            $charging = 'true'
            if ($battery.BatteryStatus -eq 1) { $charging = 'false' }
            [void]$json.Append(',"battery":' + [int]$battery.EstimatedChargeRemaining + ',"charging":' + $charging)
        }
    } catch {}
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    if (-not (Test-Path $smi)) { $smi = Join-Path $env:ProgramFiles 'NVIDIA Corporation\NVSMI\nvidia-smi.exe' }
    if (Test-Path $smi) {
        try {
            $line = & $smi --query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits 2>$null |
                Select-Object -First 1
            if ($line) {
                $parts = @($line.Split(',') | ForEach-Object { $_.Trim() })
                $gpu = New-Object Collections.Generic.List[string]
                $gpu.Add('"name":' + (Get-Json $parts[0]))
                $fields = @('util', 'memUsedMB', 'memTotalMB', 'temp')
                for ($i = 0; $i -lt 4; $i++) {
                    $number = 0.0
                    if ($parts.Count -gt $i + 1 -and [double]::TryParse($parts[$i + 1], [Globalization.NumberStyles]::Float,
                            [Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
                        if ($fields[$i] -eq 'temp') { $gpu.Add('"temp":' + $number.ToString([Globalization.CultureInfo]::InvariantCulture)) }
                        else { $gpu.Add('"' + $fields[$i] + '":' + [int][Math]::Round($number)) }
                    }
                }
                [void]$json.Append(',"gpu":{' + ($gpu -join ',') + '}')
            }
        } catch {}
    }
    [void]$json.Append('}')
    return $json.ToString()
}

# The stats sent: whether the Mac's Computer page is up (it says "watching"), for how soon again.
function Send-Stats {
    $json = Get-Stats
    if ($DryRun) {
        [IO.File]::WriteAllText((Join-Path $Here 'stats.json'), $json)
        return $false
    }
    try {
        $uri = 'http://' + $OylAddress + ':' + $OylPort + '/stats'
        $answer = Invoke-WebRequest -UseBasicParsing -Method Post -Uri $uri -Headers @{ 'X-Oyl-Code' = $OylCode } `
            -ContentType 'application/json' -Body ([Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec 10
        # Its words, and only these: "watching" (sooner), "screen-off" (now). Nothing else is done.
        $words = @(([string]$answer.Content).Trim().Split(' '))
        if ($words -contains 'screen-off') { Set-ScreenOff }
        return ($words -contains 'watching')
    } catch {
        return $false
    }
}

if ($ScreenOff) {
    Set-ScreenOff
} elseif ($Uninstall) {
    Uninstall-OylUsage
} elseif ($Install) {
    Install-OylUsage
} else {
    # One at a time: another already at it, and this one's done.
    $lock = New-Object Threading.Mutex($false, 'Local\OylUsage')
    if (-not $lock.WaitOne(0)) { exit }
    try {
        Send-Usage
        if ($DryRun) {
            [void](Send-Stats)
            Write-Host ('Stats written to ' + (Join-Path $Here 'stats.json'))
        } else {
            # Till the next run takes over, 5 minutes on.
            $until = (Get-Date).AddSeconds(270)
            while ((Get-Date) -lt $until) {
                $watching = Send-Stats
                $wait = 30
                if ($watching) { $wait = 5 }
                Start-Sleep -Seconds $wait
            }
        }
    } finally {
        $lock.ReleaseMutex()
        $lock.Dispose()
    }
}
