# Запрашивает данные живого запуска и записывает их так, как их читает харнес и kbshff.
# Секреты попадают только в .env. В argv CLI ключ не передаётся.
#Requires -Version 5.1
$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$EnvPath = Join-Path $RepoRoot ".env"
$Agents = @("month-closer", "peresort", "doc-fix", "negative-stock")

function Write-Hint([string]$Text) {
    Write-Host $Text -ForegroundColor DarkGray
}

function Read-Default([string]$Prompt, [string]$Default) {
    $suffix = if ([string]::IsNullOrWhiteSpace($Default)) { "" } else { " [$Default]" }
    $value = Read-Host "$Prompt$suffix"
    if ([string]::IsNullOrWhiteSpace($value)) {
        return $Default
    }
    return $value.Trim()
}

function Read-YesNo([string]$Prompt, [bool]$DefaultYes) {
    $suffix = if ($DefaultYes) { " [Y/n]" } else { " [y/N]" }
    $value = Read-Host "$Prompt$suffix"
    if ([string]::IsNullOrWhiteSpace($value)) {
        return $DefaultYes
    }
    return $value.Trim().ToLowerInvariant() -in @("y", "yes", "д", "да")
}

function Read-Secret([string]$Prompt) {
    $sec = Read-Host -AsSecureString $Prompt
    if ($null -eq $sec -or $sec.Length -eq 0) {
        return ""
    }
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
}

function Read-SecretOrKeep([string]$Prompt, [string]$Existing) {
    if (-not [string]::IsNullOrWhiteSpace($Existing)) {
        Write-Hint "Уже сохранено. Пустой ввод (Enter) оставляет прежнее значение."
        $replacement = Read-Secret $Prompt
        if ([string]::IsNullOrWhiteSpace($replacement)) {
            return $Existing
        }
        return $replacement
    }
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $value = Read-Secret $Prompt
        if (-not [string]::IsNullOrWhiteSpace($value)) {
            return $value
        }
        Write-Warning "Пустой ввод, попытка $attempt/3. Символы не отображаются."
    }
    throw "Нужно значение: $Prompt"
}

function Test-ValidEnvVarName([string]$Name) {
    return $Name -match '^[A-Za-z_][A-Za-z0-9_]*$'
}

function Format-DotEnvValue([string]$Value) {
    if ($Value -notmatch '[#''"\\\s]') {
        return $Value
    }
    if ($Value.Contains("'")) {
        throw "Значение содержит одинарную кавычку, его нельзя записать в .env без искажения."
    }
    return "'$Value'"
}

function Read-DotEnv([string]$Path) {
    $map = @{}
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $map
    }
    foreach ($raw in [System.IO.File]::ReadAllLines($Path)) {
        $line = $raw.Trim()
        if ($line.Length -eq 0 -or $line.StartsWith("#")) {
            continue
        }
        $eq = $line.IndexOf("=")
        if ($eq -lt 1) {
            continue
        }
        $name = $line.Substring(0, $eq).Trim()
        $value = $line.Substring($eq + 1).Trim()
        if ($value.Length -ge 2) {
            $quote = $value.Substring(0, 1)
            if (($quote -eq "'" -or $quote -eq '"') -and $value.EndsWith($quote)) {
                $value = $value.Substring(1, $value.Length - 2)
            }
        }
        $map[$name] = $value
    }
    return $map
}

function Write-DotEnv([string]$Path, [hashtable]$Map) {
    $order = @(
        "MONTH_CLOSE_URL",
        "MONTH_CLOSE_AUTH",
        "KBSHFF_BIN",
        "A2A_TOKEN",
        "KBSHFF_PROVIDER_BASE_URL",
        "KBSHFF_PROVIDER_API_KEY_ENV",
        "KBSHFF_PROVIDER_MODEL",
        "POLZA_API_KEY",
        "OPENAI_API_KEY",
        "ANSWER42_BIN",
        "ONEC_PLATFORM_DIR",
        "ONEC_MCP_CREDENTIALS_FILE"
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# Создано scripts/configure-live.ps1. Секреты не коммитить.")
    $written = @{}
    foreach ($name in $order) {
        if (-not $Map.ContainsKey($name)) {
            continue
        }
        $value = [string]$Map[$name]
        if ([string]::IsNullOrWhiteSpace($value)) {
            continue
        }
        $lines.Add("$name=$(Format-DotEnvValue $value)")
        $written[$name] = $true
    }
    foreach ($name in ($Map.Keys | Sort-Object)) {
        if ($written.ContainsKey($name)) {
            continue
        }
        $value = [string]$Map[$name]
        if ([string]::IsNullOrWhiteSpace($value)) {
            continue
        }
        $lines.Add("$name=$(Format-DotEnvValue $value)")
    }
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($Path, ($lines -join "`n") + "`n", $utf8)
}

function ConvertTo-BasicAuthorization([string]$User, [string]$Password) {
    $raw = "{0}:{1}" -f $User, $Password
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($raw)
    return "Basic " + [Convert]::ToBase64String($bytes)
}

function Get-BasicUser([string]$Header) {
    if ($Header -notmatch '^(?i)Basic\s+(\S+)$') {
        return ""
    }
    try {
        $text = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Matches[1]))
    }
    catch {
        return ""
    }
    $colon = $text.IndexOf(":")
    if ($colon -lt 1) {
        return ""
    }
    return $text.Substring(0, $colon)
}

function Read-DatabaseAuthorization([string]$Existing) {
    $savedUser = Get-BasicUser $Existing
    if ($savedUser) {
        $again = Read-Default "Пользователь базы (Enter = оставить $savedUser)" ""
        if ([string]::IsNullOrWhiteSpace($again)) {
            return $Existing
        }
        $user = $again
    }
    else {
        Write-Hint "Пользователь информационной базы публикации UT_Zakr. Пароль вводится скрыто."
        $user = Read-Default "Пользователь базы" ""
        if ([string]::IsNullOrWhiteSpace($user)) {
            throw "Нужно имя пользователя базы."
        }
    }
    $password = Read-Secret "Пароль пользователя $user"
    return ConvertTo-BasicAuthorization $user $password
}

function Resolve-Kbshff([hashtable]$Map) {
    $explicit = [string]$Map["KBSHFF_BIN"]
    if ($explicit -and (Test-Path -LiteralPath $explicit -PathType Leaf)) {
        return (Resolve-Path -LiteralPath $explicit).Path
    }
    $cmd = Get-Command kbshff -ErrorAction SilentlyContinue
    if ($cmd) {
        return $cmd.Source
    }
    $fallback = "C:\Git\Agent Kuibyshev\target\release\kbshff.exe"
    if (Test-Path -LiteralPath $fallback) {
        return $fallback
    }
    return ""
}

function Resolve-Python {
    $cmd = Get-Command python -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source)) {
        return $cmd.Source
    }
    throw "python не найден в PATH. Он нужен мосту tools/a2a-peers."
}

function Invoke-Kbshff([string]$Kbshff, [string[]]$ArgumentList) {
    & $Kbshff @ArgumentList
    if ($LASTEXITCODE -ne 0) {
        throw "kbshff завершился с кодом $LASTEXITCODE"
    }
}

function Get-McpNames([string]$Kbshff, [string]$AgentId) {
    $output = & $Kbshff config --project-root $RepoRoot --agent $AgentId --format text mcp list 2>&1
    if ($LASTEXITCODE -ne 0) {
        return @()
    }
    return @($output | Out-String)
}

function Set-McpStdio(
    [string]$Kbshff,
    [string]$AgentId,
    [string]$Name,
    [string]$Command,
    [string[]]$CommandArgs,
    [string[]]$EnvPairs,
    [int]$TimeoutMs
) {
    $listed = Get-McpNames $Kbshff $AgentId
    $text = $listed -join "`n"
    if ($text -match [regex]::Escape($Name)) {
        Invoke-Kbshff $Kbshff @(
            "config", "--project-root", $RepoRoot, "--agent", $AgentId,
            "mcp", "remove", $Name
        )
    }
    $argv = @(
        "config", "--project-root", $RepoRoot, "--agent", $AgentId,
        "mcp", "add",
        "--name", $Name,
        "--command", $Command,
        "--timeout-ms", "$TimeoutMs"
    )
    foreach ($arg in $CommandArgs) {
        $argv += @("--arg", $arg)
    }
    foreach ($pair in $EnvPairs) {
        $argv += @("--env", $pair)
    }
    Invoke-Kbshff $Kbshff $argv
}

function Import-AgentProfile([string]$Kbshff, [string]$AgentId) {
    $source = Join-Path $RepoRoot "profile\$AgentId"
    foreach ($name in @("master_prompt.md", "skills.dsl", "rules.md")) {
        $src = Join-Path $source $name
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) {
            throw "Нет файла профиля: $src"
        }
    }
    $staging = Join-Path $RepoRoot ".kuibysheff\.configure-import\$AgentId"
    if (Test-Path -LiteralPath $staging) {
        Remove-Item -LiteralPath $staging -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $staging | Out-Null
    foreach ($name in @("master_prompt.md", "skills.dsl", "rules.md")) {
        Copy-Item -LiteralPath (Join-Path $source $name) -Destination (Join-Path $staging $name) -Force
    }
    Invoke-Kbshff $Kbshff @("init", $AgentId, "--project-root", $RepoRoot, "--force")
    Invoke-Kbshff $Kbshff @(
        "config", "--project-root", $RepoRoot, "--agent", $AgentId,
        "import", "--from", $staging, "--force"
    )
}

function Set-AgentRuntime(
    [string]$Kbshff,
    [string]$AgentId,
    [string]$BaseUrl,
    [string]$Model,
    [string]$KeyEnv,
    [int]$MaxIterations,
    [int]$MaxTokens,
    [int]$MaxDurationSec
) {
    Invoke-Kbshff $Kbshff @(
        "config", "--project-root", $RepoRoot, "--agent", $AgentId,
        "provider", "set",
        "--base-url", $BaseUrl,
        "--model", $Model,
        "--api-key-env", $KeyEnv,
        "--timeout-ms", "180000",
        "--max-retries", "3"
    )
    Invoke-Kbshff $Kbshff @(
        "config", "--project-root", $RepoRoot, "--agent", $AgentId,
        "limits", "set",
        "--max-iterations", "$MaxIterations",
        "--max-tokens", "$MaxTokens",
        "--max-duration-sec", "$MaxDurationSec"
    )
}

$existing = Read-DotEnv $EnvPath
Write-Host "Живой запуск закрытия месяца. Секреты записываются в $EnvPath и не печатаются."
Write-Host ""

$mcpPath = "C:\ЛВИ\УТ\.cursor\mcp.json"
$mcpUrl = ""
if (Test-Path -LiteralPath $mcpPath -PathType Leaf) {
    try {
        $mcp = Get-Content -LiteralPath $mcpPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $server = $mcp.mcpServers.'month-close'
        if ($server) {
            $mcpUrl = [string]$server.url
        }
    }
    catch {
        Write-Warning "Не удалось прочитать $mcpPath"
    }
}

$urlDefault = [string]$existing["MONTH_CLOSE_URL"]
if (-not $urlDefault) { $urlDefault = $mcpUrl }
if (-not $urlDefault) { $urlDefault = "http://localhost/UT_Zakr/hs/mcp/" }
$monthUrl = Read-Default "URL HTTP MCP закрытия месяца" $urlDefault

$monthAuth = Read-DatabaseAuthorization ([string]$existing["MONTH_CLOSE_AUTH"])

$baseDefault = [string]$existing["KBSHFF_PROVIDER_BASE_URL"]
if (-not $baseDefault) { $baseDefault = "https://api.polza.ai/v1" }
Write-Hint "OpenAI-совместимый эндпоинт polza.ai, с суффиксом /v1."
$baseUrl = Read-Default "base_url провайдера" $baseDefault

$keyEnv = [string]$existing["KBSHFF_PROVIDER_API_KEY_ENV"]
if (-not $keyEnv) { $keyEnv = "POLZA_API_KEY" }
$keyEnv = Read-Default "Имя переменной для ключа polza.ai (не сам ключ)" $keyEnv
if (-not (Test-ValidEnvVarName $keyEnv)) {
    throw "Имя переменной '$keyEnv' недопустимо. Пример: POLZA_API_KEY"
}
$apiKey = Read-SecretOrKeep "Ключ polza.ai для $keyEnv" ([string]$existing[$keyEnv])

$modelDefault = [string]$existing["KBSHFF_PROVIDER_MODEL"]
Write-Hint "Идентификатор модели в кабинете polza.ai, один на диспетчера и специалистов."
$model = Read-Default "Модель" $modelDefault
if ([string]::IsNullOrWhiteSpace($model)) {
    throw "Нужен идентификатор модели."
}

$kbshff = Resolve-Kbshff $existing
$kbshff = Read-Default "Путь к kbshff.exe" $kbshff
if (-not $kbshff -or -not (Test-Path -LiteralPath $kbshff -PathType Leaf)) {
    throw "kbshff не найден. Укажите KBSHFF_BIN."
}
$kbshff = (Resolve-Path -LiteralPath $kbshff).Path

$a2a = [string]$existing["A2A_TOKEN"]
if (-not $a2a) {
    Write-Hint "Пустой ввод — сгенерировать Bearer для локальных A2A-серверов."
    $typed = Read-Secret "A2A_TOKEN (Enter = сгенерировать)"
    if ([string]::IsNullOrWhiteSpace($typed)) {
        $bytes = New-Object byte[] 32
        [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
        $a2a = -join ($bytes | ForEach-Object { $_.ToString("x2") })
        Write-Host "A2A_TOKEN сгенерирован и будет записан в .env."
    }
    else {
        $a2a = $typed
    }
}
else {
    $a2a = Read-SecretOrKeep "A2A_TOKEN (Enter = оставить)" $a2a
}

$python = Resolve-Python
$configureUi = Read-YesNo "Прописать Answer42 в профиль negative-stock" $false
$answer42 = [string]$existing["ANSWER42_BIN"]
$platform = [string]$existing["ONEC_PLATFORM_DIR"]
$credentials = [string]$existing["ONEC_MCP_CREDENTIALS_FILE"]
if ($configureUi) {
    if (-not $answer42) {
        $guess = Join-Path $env:USERPROFILE ".local\answer42-venv\Scripts\answer42.exe"
        if (Test-Path -LiteralPath $guess) { $answer42 = $guess }
    }
    $answer42 = Read-Default "ANSWER42_BIN" $answer42
    if (-not $platform) {
        $bins = Get-ChildItem "C:\Program Files\1cv8" -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like "8.3.*" } |
            Sort-Object Name -Descending
        foreach ($dir in $bins) {
            $candidate = Join-Path $dir.FullName "bin"
            if (Test-Path -LiteralPath $candidate) {
                $platform = $candidate
                break
            }
        }
    }
    $platform = Read-Default "ONEC_PLATFORM_DIR" $platform
    if (-not $credentials) {
        $guessCred = Join-Path $env:USERPROFILE ".local\answer42-credentials.json"
        if (Test-Path -LiteralPath $guessCred) { $credentials = $guessCred }
    }
    $credentials = Read-Default "Файл учётных данных Answer42" $credentials
    foreach ($pair in @(
            @{ Name = "ANSWER42_BIN"; Path = $answer42 },
            @{ Name = "ONEC_PLATFORM_DIR"; Path = $platform },
            @{ Name = "ONEC_MCP_CREDENTIALS_FILE"; Path = $credentials }
        )) {
        if (-not $pair.Path -or -not (Test-Path -LiteralPath $pair.Path)) {
            throw "$($pair.Name) не найден: $($pair.Path)"
        }
    }
}

$previousKeyEnv = [string]$existing["KBSHFF_PROVIDER_API_KEY_ENV"]
$existing["MONTH_CLOSE_URL"] = $monthUrl
$existing["MONTH_CLOSE_AUTH"] = $monthAuth
$existing["KBSHFF_BIN"] = $kbshff
$existing["A2A_TOKEN"] = $a2a
$existing["KBSHFF_PROVIDER_BASE_URL"] = $baseUrl
$existing["KBSHFF_PROVIDER_API_KEY_ENV"] = $keyEnv
$existing["KBSHFF_PROVIDER_MODEL"] = $model
$existing[$keyEnv] = $apiKey
if ($previousKeyEnv -and $previousKeyEnv -ne $keyEnv) {
    $existing.Remove($previousKeyEnv)
}
if ($configureUi) {
    $existing["ANSWER42_BIN"] = $answer42
    $existing["ONEC_PLATFORM_DIR"] = $platform
    $existing["ONEC_MCP_CREDENTIALS_FILE"] = $credentials
}
Write-DotEnv $EnvPath $existing
[Environment]::SetEnvironmentVariable($keyEnv, $apiKey, "Process")
[Environment]::SetEnvironmentVariable("A2A_TOKEN", $a2a, "Process")
Write-Host "Записан $EnvPath"

$serverPy = Join-Path $RepoRoot "tools\a2a-peers\server.py"
$limits = @{
    "month-closer"   = @(40, 400000, 1800)
    "peresort"       = @(30, 300000, 900)
    "doc-fix"        = @(30, 300000, 900)
    "negative-stock" = @(40, 400000, 1800)
}

foreach ($agent in $Agents) {
    Write-Host "Профиль $agent"
    Import-AgentProfile $Kbshff $agent
    $triple = $limits[$agent]
    Set-AgentRuntime $Kbshff $agent $baseUrl $model $keyEnv $triple[0] $triple[1] $triple[2]
    if ($agent -eq "month-closer") {
        Set-McpStdio $Kbshff $agent "a2a-peers" $python @($serverPy) @() 300000
    }
    if ($agent -eq "negative-stock" -and $configureUi) {
        $userHome = [Environment]::GetFolderPath("UserProfile")
        if (-not $userHome) { $userHome = $env:USERPROFILE }
        Set-McpStdio $Kbshff $agent "answer42" $answer42 @() @(
            "ONEC_PLATFORM_DIR=$platform",
            "ONEC_MCP_CREDENTIALS_FILE=$credentials",
            "USERPROFILE=$userHome",
            "HOME=$userHome"
        ) 180000
    }
    Invoke-Kbshff $Kbshff @(
        "check", "--project-root", $RepoRoot, "--agent", $agent,
        "--skip-mcp", "--skip-sandbox"
    )
    Write-Host "OK  $agent"
}

Write-Host ""
Write-Host "Готово. Статус без изменений в базе:"
Write-Host "  oscript -encoding=utf-8 harness/run.os --period 2022-09"
Write-Host "Диспетчер и специалисты A2A:"
Write-Host "  oscript -encoding=utf-8 harness/run.os --period 2022-09 --dispatch"
Write-Host "Расчёт месяца дополнительно требует --start --confirm-mutations."
