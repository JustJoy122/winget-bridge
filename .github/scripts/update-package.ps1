param (
    [string]$PackageId,
    [string]$Type,
    [string]$TargetRepo,
    [string]$AssetRegex,
    [string]$Urls,
    [string]$ReleaseNotesUrl,
    [string]$VersionRegex,
    [string]$InheritDependencies = "false",
    [int]$DisplayVersionSegments = 0          # 新增：DisplayVersion 取版本号的前 N 段；0 表示不修正
)

# ===== 提交前净化 komac 直拷 release body 带来的 editorial 问题 =====
function Sanitize-ReleaseNotes {
    param([string]$VersionDir, [string]$PackageId)

    $localeFiles = Get-ChildItem -Path $VersionDir -Filter "$PackageId.locale.*.yaml" -ErrorAction SilentlyContinue
    foreach ($f in $localeFiles) {
        $isZh = $f.Name -match '\.locale\.zh-CN\.yaml$'
        $isEn = $f.Name -match '\.locale\.en-US\.yaml$'
        if (-not ($isZh -or $isEn)) { continue }

        $raw = Get-Content $f.FullName -Raw
        $nl = if ($raw -match "`r`n") { "`r`n" } else { "`n" }
        $lines = Get-Content $f.FullName

        $start = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^ReleaseNotes:\s*\|-?\s*$') { $start = $i; break }
        }
        if ($start -lt 0) { continue }

        $end = $lines.Count
        for ($i = $start + 1; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^[A-Za-z][A-Za-z0-9_-]*\s*:') { $end = $i; break }
        }
        $block = if ($end -gt $start + 1) { @($lines[($start + 1)..($end - 1)]) } else { @() }

        # 截断孤立语言标记及其后的另一种语言整段（#504693 / #515013 的根因）
        $marker = if ($isZh) { '^\s*(English|English\s*:)\s*$' } else { '^\s*(中文|简体中文|中文\s*:)\s*$' }
        for ($i = 0; $i -lt $block.Count; $i++) {
            if ($block[$i] -match $marker) {
                $block = if ($i -eq 0) { @() } else { @($block[0..($i - 1)]) }
                break
            }
        }
        # 去掉下载表格、分隔线与 changelog 纯链接行
        $block = @($block | Where-Object {
            $_ -notmatch '^\s*[-─═┬┼┴│]+\s*$' -and
            $_ -notmatch '^\s*(Full changelog|完整变更日志|Downloads|下载)\s*[·:：]?\s*$'
        })
        while ($block.Count -gt 0 -and $block[-1].Trim() -eq '') {
            $block = @($block[0..($block.Count - 2)])
        }
        if ($block.Count -eq 0) { continue }

        $head = @($lines[0..$start])
        $tail = if ($end -lt $lines.Count) { @($lines[$end..($lines.Count - 1)]) } else { @() }
        Set-Content -Path $f.FullName -Value (($head + $block + $tail) -join $nl) -NoNewline -Encoding utf8
        Write-Host "Sanitized ReleaseNotes -> $($f.Name)"
    }
}

$ErrorActionPreference = "Stop"
Write-Host "Checking updates for: $PackageId (Type: $Type, InheritDependencies: $InheritDependencies, DisplayVersionSegments: $DisplayVersionSegments)"

$headers = @{
    "Authorization" = "Bearer $env:WINGET_TOKEN"
    "User-Agent" = "Winget-Bridge-Action"
}

$latestVersion = ""
$downloadUrls = @()

if ($Type -eq "github") {
    $releaseUrl = "https://api.github.com/repos/$TargetRepo/releases/latest"
    $release = Invoke-RestMethod -Uri $releaseUrl -Headers $headers -TimeoutSec 30

    $latestVersion = $release.tag_name -replace '^v', ''
    Write-Host "Upstream latest version: $latestVersion"

    if (-not $ReleaseNotesUrl) { $ReleaseNotesUrl = $release.html_url }

    $assets = $release.assets | Where-Object { $_.name -match $AssetRegex }
    if (-not $assets) { Write-Error "Cannot find asset matching regex: $AssetRegex"; exit 1 }
    
    foreach ($asset in $assets) {
        $arch = "x64"
        if ($asset.name -match "arm64|aarch64|arm-64") { $arch = "arm64" }
        elseif ($asset.name -match "x86-64|x86_64|amd64|x64") { $arch = "x64" }
        elseif ($asset.name -match "x86|ia32|32bit|i386") { $arch = "x86" }
        $downloadUrls += "$($asset.browser_download_url)|$arch"
    }
} elseif ($Type -eq "fixed_url") {
    $urlArray = $Urls.Split(",")
    $downloadUrls = $urlArray
    $firstUrl = $urlArray[0].Split("|")[0]
    $tempFile = "temp_setup.exe"
    curl.exe -L -s -f --connect-timeout 15 --max-time 180 -o $tempFile $firstUrl
    if (-not (Test-Path $tempFile)) { Write-Error "Failed to download fixed URL"; exit 1 }
    $exeVersion = (Get-Item $tempFile).VersionInfo.ProductVersion
    $rawVersion = $exeVersion -replace ',', '.' -replace ' ', ''
    $latestVersion = $rawVersion
    $segments = $latestVersion.Split('.')
    if ($segments.Length -eq 4 -and $segments[3] -eq '0') {
        $latestVersion = $segments[0..2] -join '.'
    }
    Remove-Item $tempFile -Force
}

$parts = $PackageId.Split('.')
$firstLetter = $parts[0].Substring(0, 1).ToLower()
$manifestPath = "$firstLetter/" + ($parts -join '/')
$wingetApiUrl = "https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/$manifestPath"

$existingVersions = @()
try {
    $manifests = Invoke-RestMethod -Uri $wingetApiUrl -Headers $headers -TimeoutSec 30
    $existingVersions = $manifests | Where-Object { $_.type -eq "dir" } | Select-Object -ExpandProperty name
} catch {}

$isUpToDate = $existingVersions -contains $latestVersion
$status = "Unknown"
$prLink = ""
$newVersion = $latestVersion

if ($isUpToDate) {
    Write-Host "Already up to date."
    $status = "✅ 已是最新"
} else {
    Write-Host "Checking for open PRs..."
    $searchQuery = "repo:microsoft/winget-pkgs is:pr is:open $PackageId"
    $searchUrl = "https://api.github.com/search/issues?q=$([uri]::EscapeDataString($searchQuery))"
    $searchResult = Invoke-RestMethod -Uri $searchUrl -Headers $headers -TimeoutSec 30
    $validPr = $searchResult.items | Where-Object { $_.title -match [regex]::Escape($PackageId) } | Select-Object -First 1

    if ($validPr) {
        Write-Host "Found existing open PR. Skipping."
        $status = "⏳ PR 等待审核"
        $prLink = $validPr.html_url
    } else {
        Write-Host "No open PRs found. Submitting new PR..."

        # 只有在显式要求时才继承依赖
        $inheritedDependencies = @{}
        if ($InheritDependencies -eq "true" -and $existingVersions.Count -gt 0) {
            # 按语义版本排序选最近旧版本（排除当前最新版）
            $oldVersion = $existingVersions | Where-Object { $_ -ne $latestVersion } | Sort-Object {
                $v = $_ -replace '[^0-9\.]', ''
                try { [version]$v } catch { [version]'0.0.0' }
            } -Descending | Select-Object -First 1

            if ($oldVersion) {
                Write-Host "Attempting to inherit dependencies from old version: $oldVersion"
                $rawUrl = "https://raw.githubusercontent.com/microsoft/winget-pkgs/master/manifests/$manifestPath/$oldVersion/$PackageId.installer.yaml"
                $oldYamlFile = "old_installer.yaml"
                Remove-Item $oldYamlFile -Force -ErrorAction SilentlyContinue

                curl.exe -L -s -f --connect-timeout 10 --max-time 20 -o $oldYamlFile $rawUrl

                if (Test-Path $oldYamlFile) {
                    $oldYamlText = Get-Content $oldYamlFile -Raw
                    if ($oldYamlText -match 'Dependencies:') {
                        $blocks = $oldYamlText -split '(?=- Architecture:)'
                        foreach ($block in $blocks) {
                            if ($block -match 'Architecture:\s*(?<arch>\w+)' -and $block -match 'PackageIdentifier:\s*(?<dep>[\w\.\+\-]+)') {
                                $arch = $Matches['arch']
                                $dep = $Matches['dep']
                                $inheritedDependencies[$arch] = $dep
                                Write-Host "  -> Found inherited dependency for $arch : $dep"
                            }
                        }
                    } else {
                        Write-Host "  -> Old manifest has no Dependencies."
                    }
                    Remove-Item $oldYamlFile -Force -ErrorAction SilentlyContinue
                } else {
                    Write-Host "  -> Failed to download old manifest within timeout. Skipping inheritance."
                }
            }
        } else {
            Write-Host "Dependency inheritance not enabled for this package. Skipping."
        }

        # 下载 Komac
        $komacApiUrl = "https://api.github.com/repos/russellbanks/Komac/releases/latest"
        $komacRelease = Invoke-RestMethod -Uri $komacApiUrl -Headers $headers -TimeoutSec 30
        $komacAsset = $komacRelease.assets | Where-Object { $_.name -match "x86_64-pc-windows-msvc\.exe$" } | Select-Object -First 1
        curl.exe -L -s -f --connect-timeout 15 --max-time 120 -o komac.exe $komacAsset.browser_download_url

        # ===== 改动①：只生成 manifest 到本地 out/，不提交（--exit） =====
        if (Test-Path "out") { Remove-Item "out" -Recurse -Force }
        New-Item -ItemType Directory -Force -Path "out" | Out-Null

        $komacArgs = @("update", $PackageId, "--version", $latestVersion, "--token", $env:WINGET_TOKEN, "--output", "out", "--exit")
        if ($ReleaseNotesUrl) { $komacArgs += "--release-notes-url"; $komacArgs += $ReleaseNotesUrl }
        foreach ($urlInfo in $downloadUrls) { $komacArgs += "--urls"; $komacArgs += $urlInfo }

        $genOutput = & ./komac.exe $komacArgs 2>&1 | Out-String
        Write-Host $genOutput

        # ===== 改动②：提交前修正 ARP 字段（komac 会继承旧 DisplayVersion，不会自己更新） =====
               # ===== 改动②：提交前修正 ARP 字段（komac 会继承旧 DisplayVersion，不会自己更新） =====
        if ($DisplayVersionSegments -gt 0) {
            $vp = $latestVersion.Split('.')
            $n = [Math]::Min($DisplayVersionSegments, $vp.Count)
            $displayVer = ($vp[0..($n - 1)] -join '.')
            $installerFile = "out/$manifestPath/$latestVersion/$PackageId.installer.yaml"
            if (Test-Path $installerFile) {
                $content = Get-Content $installerFile -Raw
                $patched = $content -replace '(?m)^([ \t]*(?:-[ \t]+)?DisplayVersion:[ \t]*)[^\r\n]*', ('${1}' + $displayVer)
                if ($patched -eq $content) {
                    Write-Error "DisplayVersion patch matched nothing in $installerFile; aborting to avoid a wrong PR"
                    exit 1
                }
                Set-Content -Path $installerFile -Value $patched -NoNewline -Encoding utf8
                Write-Host "Patched DisplayVersion -> $displayVer in $installerFile"
            } else {
                Write-Error "$installerFile not found; aborting DisplayVersion patch"
                exit 1
            }
        }

        # ===== 改动③：净化 ReleaseNotes（双语重复 / 下载表格 / 孤立语言标记） =====
        Sanitize-ReleaseNotes -VersionDir "out/$manifestPath/$latestVersion" -PackageId $PackageId

        # ===== 改动④：从本地目录提交 PR =====
        $komacOutput = & ./komac.exe submit "out" -y --token $env:WINGET_TOKEN 2>&1 | Out-String
        Write-Host $komacOutput

        if ($komacOutput -match 'https://github\.com/microsoft/winget-pkgs/pull/(\d+)') {
            $prLink = $Matches[0]
            $prNumber = $Matches[1]
            $status = "🚀 已自动提交 PR"

            $getPrUrl = "https://api.github.com/repos/microsoft/winget-pkgs/pulls/$prNumber"
            $prData = Invoke-RestMethod -Uri $getPrUrl -Headers $headers -TimeoutSec 30
            $newBody = $prData.body + "`n`n---`n*This PR was automatically generated by [winget-bridge](https://github.com/$env:GITHUB_REPOSITORY).*"
            $patchBody = @{ body = $newBody } | ConvertTo-Json
            Invoke-RestMethod -Uri "https://api.github.com/repos/microsoft/winget-pkgs/pulls/$prNumber" -Method Patch -Headers $headers -Body $patchBody -ContentType "application/json" -TimeoutSec 30
        } else {
            $status = "⚠️ PR 提交可能失败"
        }
    }
}

$resultDir = "results"
if (-not (Test-Path $resultDir)) { New-Item -ItemType Directory -Path $resultDir | Out-Null }

$resultData = @{
    PackageId = $PackageId
    Version = $newVersion
    Status = $status
    PRLink = $prLink
    Timestamp = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
}

Write-Host "WRITING JSON: Version = $newVersion, Status = $status"
$resultData | ConvertTo-Json | Out-File -FilePath "$resultDir/$($PackageId).json" -Encoding utf8

exit 0
