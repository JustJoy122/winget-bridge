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

if ($Type -eq "github") {
    $releaseUrl = "https://api.github.com/repos/$TargetRepo/releases/latest"
    $release = Invoke-RestMethod -Uri $releaseUrl -Headers $headers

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
    # (保持不变)
    $urlArray = $Urls.Split(",")
    $downloadUrls = $urlArray
    $firstUrl = $urlArray[0].Split("|")[0]
    $tempFile = "temp_setup.exe"
    curl.exe -L -s -f -o $tempFile $firstUrl
    $exeVersion = (Get-Item $tempFile).VersionInfo.ProductVersion
    $rawVersion = $exeVersion -replace ',', '.' -replace ' ', ''
    $latestVersion = $rawVersion
    $segments = $latestVersion.Split('.')
    if ($segments.Length -eq 4 -and $segments[3] -eq '0') {
        $latestVersion = $segments[0..2] -join '.'
    }
    Remove-Item $tempFile -Force
}

# ==========================================
# 获取路径与旧版本信息
# ==========================================
$parts = $PackageId.Split('.')
$firstLetter = $parts[0].Substring(0, 1).ToLower()
$manifestPath = "$firstLetter/" + ($parts -join '/')
$wingetApiUrl = "https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/$manifestPath"

$existingVersions = @()
try {
    $manifests = Invoke-RestMethod -Uri $wingetApiUrl -Headers $headers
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
    $searchResult = Invoke-RestMethod -Uri $searchUrl -Headers $headers
    $validPr = $searchResult.items | Where-Object { $_.title -match [regex]::Escape($PackageId) } | Select-Object -First 1

    if ($validPr) {
        Write-Host "Found existing open PR. Skipping."
        $status = "⏳ PR 等待审核"
        $prLink = $validPr.html_url
    } else {
        Write-Host "No open PRs found. Submitting new PR..."
        
        # ==========================================
        # 💡 核心逻辑：读取旧版本的依赖项
        # ==========================================
        $inheritedDependencies = @{}
        if ($existingVersions.Count -gt 0) {
            # 简单粗暴：直接取数组里的第一个作为旧版本（GitHub API 默认按名称排序，通常够用）
            $oldVersion = $existingVersions | Select-Object -Last 1
            Write-Host "Attempting to inherit dependencies from old version: $oldVersion"
            
            $oldInstallerUrl = "https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/$manifestPath/$oldVersion/$PackageId.installer.yaml"
            try {
                $oldFileData = Invoke-RestMethod -Uri $oldInstallerUrl -Headers $headers
                # GitHub API 返回的是 Base64，需要解码
                $oldYamlText = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($oldFileData.content))
                
                # 用正则解析旧 YAML 中的依赖项 (匹配 Architecture 和 Dependencies)
                # 匹配格式：Architecture: x64 ... Dependencies: ... - PackageIdentifier: xxx
                $archMatches = [regex]::Matches($oldYamlText, 'Architecture:\s*(?<arch>\w+)[\s\S]*?(?:Dependencies:[\s\S]*?PackageIdentifier:\s*(?<dep>[\w\.\+\-]+))')
                foreach ($match in $archMatches) {
                    $arch = $match.Groups['arch'].Value
                    $dep = $match.Groups['dep'].Value
                    $inheritedDependencies[$arch] = $dep
                    Write-Host "  -> Found inherited dependency for $arch : $dep"
                }
            } catch {
                Write-Host "  -> Failed to read old manifest for dependencies (might be first update or format issue)."
            }
        }

        # ==========================================
        # 下载 Komac 并生成清单（不提交）
        # ==========================================
        $komacApiUrl = "https://api.github.com/repos/russellbanks/Komac/releases/latest"
        $komacRelease = Invoke-RestMethod -Uri $komacApiUrl -Headers $headers
        $komacAsset = $komacRelease.assets | Where-Object { $_.name -match "x86_64-pc-windows-msvc\.exe$" } | Select-Object -First 1
        curl.exe -L -s -f -o komac.exe $komacAsset.browser_download_url
        
        $outputDir = "manifests_temp"
        if (Test-Path $outputDir) { Remove-Item -Recurse -Force $outputDir }
        New-Item -ItemType Directory -Path $outputDir | Out-Null

        $komacArgs = @("update", $PackageId, "--version", $latestVersion, "--token", $env:WINGET_TOKEN)
        if ($ReleaseNotesUrl) { $komacArgs += "--release-notes-url"; $komacArgs += $ReleaseNotesUrl }
        foreach ($urlInfo in $downloadUrls) { $komacArgs += "--urls"; $komacArgs += $urlInfo }
        
        $komacOutput = & ./komac.exe $komacArgs 2>&1 | Out-String
        Write-Host $komacOutput
        
        # ==========================================
        # 💡 核心逻辑：将继承的依赖注入到新 YAML
        # ==========================================
        $installerFile = Join-Path $outputDir "$PackageId.installer.yaml"
        if (Test-Path $installerFile) {
            $content = Get-Content $installerFile -Raw
            
            foreach ($urlInfo in $downloadUrls) {
                $arch = $urlInfo.Split("|")[1]
                $url = $urlInfo.Split("|")[0]
                
                if ($inheritedDependencies.ContainsKey($arch)) {
                    $depName = $inheritedDependencies[$arch]
                    Write-Host "Injecting dependency for $arch : $depName"
                    
                    # 正则：找到对应的 InstallerUrl，在其后的 InstallerSha256 下面插入依赖
                    $pattern = "(?s)(InstallerUrl:\s*$([regex]::Escape($url))\s*`n\s*InstallerSha256:\s*[A-Fa-f0-9]+)"
                    $replacement = "`$1`n  Dependencies:`n    PackageDependencies:`n    - PackageIdentifier: $depName"
                    
                    $content = $content -replace $pattern, $replacement
                }
            }
            Set-Content -Path $installerFile -Value $content -Encoding utf8
            Write-Host "Dependencies injection complete."
        }

        # ==========================================
        # 使用 wingetcreate 提交
        # ==========================================
        Write-Host "Submitting manifest via wingetcreate..."
        $wingetCreateOutput = wingetcreate submit $outputDir --token $env:WINGET_TOKEN 2>&1 | Out-String
        Write-Host $wingetCreateOutput
        
        if ($wingetCreateOutput -match 'https://github\.com/microsoft/winget-pkgs/pull/(\d+)') {
            $prLink = $Matches[0]
            $prNumber = $Matches[1]
            $status = "🚀 已自动提交 PR"
            
            $getPrUrl = "https://api.github.com/repos/microsoft/winget-pkgs/pulls/$prNumber"
            $prData = Invoke-RestMethod -Uri $getPrUrl -Headers $headers
            $newBody = $prData.body + "`n`n---`n*This PR was automatically generated by [winget-bridge](https://github.com/$env:GITHUB_REPOSITORY).*"
            $patchBody = @{ body = $newBody } | ConvertTo-Json
            Invoke-RestMethod -Uri "https://api.github.com/repos/microsoft/winget-pkgs/pulls/$prNumber" -Method Patch -Headers $headers -Body $patchBody -ContentType "application/json"
        } else {
            $status = "⚠️ PR 提交可能失败"
        }
    }
}

# ==========================================
# 写入状态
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
