param (
    [string]$PackageId,
    [string]$Type,
    [string]$TargetRepo,
    [string]$AssetRegex,
    [string]$Urls,
    [string]$ReleaseNotesUrl,
    [string]$VersionRegex
)

$ErrorActionPreference = "Stop"
Write-Host "Checking updates for: $PackageId (Type: $Type)"

$headers = @{
    "Authorization" = "Bearer $env:WINGET_TOKEN"
    "User-Agent" = "Winget-Bridge-Action"
}

$latestVersion = ""
$downloadUrls = @()

# ==========================================
# 1 & 2. 获取上游最新版本与下载链接
# ==========================================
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
    Write-Host "Downloading fixed URL: $firstUrl"
    curl.exe -L -s -f --connect-timeout 15 --max-time 180 -o $tempFile $firstUrl
    if (-not (Test-Path $tempFile)) { Write-Error "Failed to download fixed URL"; exit 1 }
    $exeVersion = (Get-Item $tempFile).VersionInfo.ProductVersion
    $rawVersion = $exeVersion -replace ',', '.' -replace ' ', ''
    if ($VersionRegex) {
        if ($rawVersion -match $VersionRegex) {
            if ($Matches.Count -gt 1) { $latestVersion = $Matches[1] } else { $latestVersion = $Matches[0] }
        } else { Write-Error "VersionRegex mismatch"; exit 1 }
    } else {
        $latestVersion = $rawVersion
        $segments = $latestVersion.Split('.')
        if ($segments.Length -eq 4 -and $segments[3] -eq '0') {
            $latestVersion = $segments[0..2] -join '.'
        }
    }
    Remove-Item $tempFile -Force
} else {
    Write-Error "Unknown Type: $Type"
    exit 1
}

# ==========================================
# 3. 获取 winget-pkgs 路径与旧版本列表
# ==========================================
$parts = $PackageId.Split('.')
$firstLetter = $parts[0].Substring(0, 1).ToLower()
$manifestPath = "$firstLetter/" + ($parts -join '/')
$wingetApiUrl = "https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/$manifestPath"

$existingVersions = @()
try {
    $manifests = Invoke-RestMethod -Uri $wingetApiUrl -Headers $headers -TimeoutSec 30
    $existingVersions = $manifests | Where-Object { $_.type -eq "dir" } | Select-Object -ExpandProperty name
} catch {
    Write-Host "Package manifest directory not found."
}

$isUpToDate = $existingVersions -contains $latestVersion
$status = "Unknown"
$prLink = ""
$newVersion = $latestVersion

# ==========================================
# 4. 查重与提交
# ==========================================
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
        Write-Host "No open PRs found. Generating manifests locally..."

        # ==========================================
        # 💡 正确选择旧版本（按数字语义排序）
        # ==========================================
        $inheritedDependencies = @{}
        if ($existingVersions.Count -gt 0) {
            $oldVersion = $existingVersions | Where-Object { $_ -ne $latestVersion } | Sort-Object {
                if ($_ -match '(\d+)\.(\d+)\.(\d+)') {
                    [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"
                } else { [version]"0.0.0" }
            } -Descending | Select-Object -First 1

            if ($oldVersion) {
                Write-Host "Attempting to inherit dependencies from old version: $oldVersion"
                $rawInstallerUrl = "https://raw.githubusercontent.com/microsoft/winget-pkgs/master/manifests/$manifestPath/$oldVersion/$PackageId.installer.yaml"
                $rawSingleUrl = "https://raw.githubusercontent.com/microsoft/winget-pkgs/master/manifests/$manifestPath/$oldVersion/$PackageId.yaml"
                $oldYamlFile = "old_installer.yaml"
                Remove-Item $oldYamlFile -Force -ErrorAction SilentlyContinue

                # 先尝试多文件格式的 installer.yaml，失败则尝试单文件格式
                curl.exe -L -s -f --connect-timeout 10 --max-time 15 -o $oldYamlFile $rawInstallerUrl
                if (-not (Test-Path $oldYamlFile)) {
                    curl.exe -L -s -f --connect-timeout 10 --max-time 15 -o $oldYamlFile $rawSingleUrl
                }

                if (Test-Path $oldYamlFile) {
                    $oldYamlText = Get-Content $oldYamlFile -Raw
                    if ($oldYamlText -match 'Dependencies:') {
                        $blocks = $oldYamlText -split '(?=- Architecture:)'
                        foreach ($block in $blocks) {
                            if ($block -match 'Architecture:\s*(?<arch>\w+)' -and $block -match 'Dependencies:[\s\S]*?PackageIdentifier:\s*(?<dep>[\w\.\+\-]+)') {
                                $arch = $Matches['arch']
                                $dep = $Matches['dep']
                                $inheritedDependencies[$arch] = $dep
                                Write-Host "  -> Inherited dependency for $arch : $dep"
                            }
                        }
                    } else {
                        Write-Host "  -> Old manifest has no Dependencies, skipping inheritance."
                    }
                    Remove-Item $oldYamlFile -Force -ErrorAction SilentlyContinue
                } else {
                    Write-Host "  -> Old manifest not found or timeout, skipping inheritance."
                }
            }
        }

        # ==========================================
        # 下载 Komac（带超时）并生成本地清单（不加 --submit）
        # ==========================================
        $komacApiUrl = "https://api.github.com/repos/russellbanks/Komac/releases/latest"
        $komacRelease = Invoke-RestMethod -Uri $komacApiUrl -Headers $headers -TimeoutSec 30
        $komacAsset = $komacRelease.assets | Where-Object { $_.name -match "x86_64-pc-windows-msvc\.exe$" } | Select-Object -First 1
        curl.exe -L -s -f --connect-timeout 15 --max-time 60 -o komac.exe $komacAsset.browser_download_url

        if (Test-Path "manifests") { Remove-Item -Recurse -Force "manifests" }

        $komacArgs = @("update", $PackageId, "--version", $latestVersion, "--token", $env:WINGET_TOKEN)
        if ($ReleaseNotesUrl) { $komacArgs += "--release-notes-url"; $komacArgs += $ReleaseNotesUrl }
        foreach ($urlInfo in $downloadUrls) { $komacArgs += "--urls"; $komacArgs += $urlInfo }

        Write-Host "Running komac update (local generation only)..."
        $komacOutput = & ./komac.exe $komacArgs 2>&1 | Out-String
        Write-Host $komacOutput

        # ==========================================
        # 💡 注入继承的依赖
        # ==========================================
        $generatedDir = "manifests/$manifestPath/$latestVersion"
        $installerFile = "$generatedDir/$PackageId.installer.yaml"
        if ((Test-Path $installerFile) -and $inheritedDependencies.Count -gt 0) {
            $content = Get-Content $installerFile -Raw
            foreach ($urlInfo in $downloadUrls) {
                $arch = $urlInfo.Split("|")[1]
                $url = $urlInfo.Split("|")[0]
                if ($inheritedDependencies.ContainsKey($arch)) {
                    $depName = $inheritedDependencies[$arch]
                    Write-Host "Injecting dependency for $arch : $depName"
                    $pattern = "(?s)(InstallerUrl:\s*$([regex]::Escape($url))\s*`n\s*InstallerSha256:\s*[A-Fa-f0-9]+)"
                    $replacement = "`$1`n  Dependencies:`n    PackageDependencies:`n    - PackageIdentifier: $depName"
                    $content = $content -replace $pattern, $replacement
                }
            }
            Set-Content -Path $installerFile -Value $content -Encoding utf8
            Write-Host "Dependencies injection complete."
        }

        # ==========================================
        # 💡 通过 sparse git clone + API 创建 PR（完全非交互）
        # ==========================================
        $forkOwner = $env:GITHUB_REPOSITORY_OWNER
        $branchName = "update-$($PackageId.Replace('.', '-'))-$latestVersion"
        $forkDir = Join-Path $env:RUNNER_TEMP "winget-pkgs-fork"

        if (Test-Path $forkDir) { Remove-Item -Recurse -Force $forkDir }

        Write-Host "Syncing fork $forkOwner/winget-pkgs with upstream..."
        try {
            $syncBody = @{ branch = "master" } | ConvertTo-Json
            Invoke-RestMethod -Uri "https://api.github.com/repos/$forkOwner/winget-pkgs/merge-upstream" -Method Post -Headers $headers -Body $syncBody -ContentType "application/json" -TimeoutSec 30 | Out-Null
            Write-Host "Fork synced."
        } catch {
            Write-Host "Fork sync returned non-fatal response, continuing..."
        }

        Write-Host "Sparse cloning fork..."
        $authUrl = "https://x-access-token:$env:WINGET_TOKEN@github.com/$forkOwner/winget-pkgs.git"
        git clone --depth 1 --filter=blob:none --sparse $authUrl $forkDir 2>&1 | Write-Host
        git -C $forkDir sparse-checkout set "manifests/$manifestPath" 2>&1 | Write-Host

        $targetForkManifestDir = Join-Path $forkDir "manifests/$manifestPath/$latestVersion"
        New-Item -ItemType Directory -Force -Path $targetForkManifestDir | Out-Null
        Copy-Item -Path "$generatedDir/*" -Destination $targetForkManifestDir -Force

        git -C $forkDir checkout -b $branchName 2>&1 | Write-Host
        git -C $forkDir add "manifests/$manifestPath/$latestVersion" 2>&1 | Write-Host
        git -C $forkDir commit -m "Update: $PackageId to $latestVersion" 2>&1 | Write-Host
        git -C $forkDir push origin HEAD 2>&1 | Write-Host

        Write-Host "Creating PR via GitHub API..."
        $prBody = @"
Automated WinGet manifest update for **$PackageId** to version **$latestVersion**.

---
*This PR was automatically generated by [winget-bridge](https://github.com/$env:GITHUB_REPOSITORY).*
"@
        $prPayload = @{
            title = "Update: $PackageId to $latestVersion"
            head  = "${forkOwner}:$branchName"
            base  = "master"
            body  = $prBody
        } | ConvertTo-Json

        try {
            $prResponse = Invoke-RestMethod -Uri "https://api.github.com/repos/microsoft/winget-pkgs/pulls" -Method Post -Headers $headers -Body $prPayload -ContentType "application/json" -TimeoutSec 30
            $prLink = $prResponse.html_url
            $status = "🚀 已自动提交 PR"
            Write-Host "PR created: $prLink"
        } catch {
            Write-Host "PR creation failed: $_"
            $status = "⚠️ PR 提交可能失败"
        }

        Remove-Item -Recurse -Force $forkDir -ErrorAction SilentlyContinue
    }
}

# ==========================================
# 5. 写入状态文件
# ==========================================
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