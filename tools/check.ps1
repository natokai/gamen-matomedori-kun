# コミットの前に行う検査を、1つのコマンドでまとめて行う（TST-0103、TST-0104）。警告も失敗とみなす。
$root = Split-Path $PSScriptRoot
$env:PUB_CACHE = "$root\runtime\pub-cache"
$env:PYTHONUTF8 = '1'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'  # 利用状況を外部へ送らせない
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$bin = "$root\.venv\Scripts"
# 修正版のない脆弱性の例外。Pillow 13.0.0の ImageMath の問題で、ImageMath は使わず、アプリにも同梱しない。
# 2026-12-26に、修正版がまだないことを確かめた
$accepted = @('--ignore-vuln', 'CVE-2026-137940')

$checks = [ordered]@{
    'Lint（Python）'      = { & "$using:bin\ruff.exe" check engine tools }
    '書式（Python）'      = { & "$using:bin\ruff.exe" format --check engine tools }
    '型の検査（Python）'  = { & "$using:bin\mypy.exe" }
    # engine を別の処理として動かすテストは遅いので、分けて同時に行う。どちらにもないテストは出ない
    'テスト（起動あり）'  = { & "$using:bin\python.exe" -X utf8 -m pytest engine/tests/test_main.py engine/tests/test_edit_flow.py }
    'テスト（Python）'    = { & "$using:bin\python.exe" -X utf8 -m pytest --ignore engine/tests/test_main.py --ignore engine/tests/test_edit_flow.py }
    '脆弱性（同梱）'      = { & "$using:bin\pip-audit.exe" --disable-pip --require-hashes -r engine/requirements.txt }
    '脆弱性（開発用）'    = { & "$using:bin\pip-audit.exe" --disable-pip --require-hashes -r engine/requirements-dev.txt @using:accepted }
    '型とLint（Flutter）' = { Set-Location app; flutter --no-version-check analyze --no-pub --fatal-infos --fatal-warnings }
    'テスト（Flutter）'   = { Set-Location app; flutter --no-version-check test --no-pub }
}
$jobs = foreach ($name in $checks.Keys) {
    Start-ThreadJob -Name $name -ThrottleLimit 4 -ScriptBlock ([scriptblock]::Create(
        "Set-Location '$root'; `$output = & { $($checks[$name]) } 2>&1 | Out-String; [pscustomobject]@{ Code = `$LASTEXITCODE; Output = `$output }"))
}
$failed = 0
foreach ($job in $jobs) {
    $result = $job | Receive-Job -Wait
    if ($null -ne $result -and $result.Code -eq 0) { Write-Output "合格: $($job.Name)" }
    else { $failed++; Write-Output "不合格: $($job.Name)"; Write-Output $result.Output }
}
if ($failed) { Write-Output "$failed 件が不合格です。"; exit 1 }
Write-Output 'すべて合格です。'
