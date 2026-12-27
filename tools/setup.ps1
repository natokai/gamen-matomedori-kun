# 開発に使う道具を、このフォルダの中だけに入れる。PC全体の環境は変えない。
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$python = "$root\runtime\python\python.exe"
$env:PIP_DISABLE_PIP_VERSION_CHECK = '1'
$env:PUB_CACHE = "$root\runtime\pub-cache"
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'  # 利用状況を外部へ送らせない

function Invoke-Tool([string]$name, [scriptblock]$command) {
    & $command
    if ($LASTEXITCODE -ne 0) { throw "$name に失敗しました（終了コード $LASTEXITCODE）" }
}

if (-not (Test-Path $python)) {
    # `py` は、旧式のPython LauncherがあるPCではそちらを指すので使わない。版は、新しいものが出ても変わらないよう最後まで書く
    Invoke-Tool 'Pythonの導入' { pymanager install --target "$root\runtime\python" 3.14.11 }
}
$version = & $python -c "import platform; print(platform.python_version())"
if ($version -ne '3.14.11') { throw "Python 3.14.11 が必要ですが、$version が入っています。" }

Invoke-Tool 'pipの用意' { & $python -E -s -m ensurepip }
# onnxruntimeが求める部品のうち、読み取りに使わないもの（protobuf、flatbuffers）は入れない。使うものは一覧にすべて書く
Invoke-Tool '同梱する部品の導入' { & $python -E -s -m pip install --no-deps --require-hashes --only-binary :all: -r "$root\engine\requirements.txt" }
if (-not (Test-Path "$root\.venv")) {
    Invoke-Tool '仮想環境の作成' { & $python -E -s -m venv --system-site-packages "$root\.venv" }
}
Invoke-Tool '開発用の部品の導入' { & "$root\.venv\Scripts\python.exe" -m pip install --require-hashes --only-binary :all: -r "$root\engine\requirements-dev.txt" }

# 文字の認識用のデータ。配布元のwheelから、使う2つと利用条件だけを取り出し、中身を確かめる
$models = "$root\runtime\models"
$hashes = @{
    'PP-OCRv6_det_small.onnx' = '090f04abcd9d9a7498bc4ebf677e4cb9bdce1fe4197ddb7e529f1ef44e1ff94f'
    'PP-OCRv6_rec_small.onnx' = '6f327246b50388f3c176ae304bd95767ea6dc0c9ae92153ef8cbe210b3c14884'
}
$missing = $hashes.Keys | Where-Object { -not (Test-Path "$models\$_") }
if ($missing) {
    $wheels = "$root\runtime\wheels"
    Invoke-Tool '認識用のデータの取得' { & $python -E -s -m pip download --no-deps --require-hashes --only-binary :all: -d $wheels -r "$root\engine\requirements-models.txt" }
    New-Item $models -ItemType Directory -Force | Out-Null
    $archive = [IO.Compression.ZipFile]::OpenRead((Get-Item "$wheels\rapidocr-*.whl").FullName)
    try {
        foreach ($entry in $archive.Entries) {
            if ($hashes.ContainsKey($entry.Name) -or $entry.FullName -match '\.dist-info/licenses/(LICENSE|MODEL_LICENSES\.md)$') {
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, "$models\$($entry.Name)", $true)
            }
        }
    } finally { $archive.Dispose() }
    Remove-Item $wheels -Recurse
}
foreach ($name in $hashes.Keys) {
    if ((Get-FileHash "$models\$name" -Algorithm SHA256).Hash -ne $hashes[$name]) { throw "$name の中身が違います。" }
}
Push-Location "$root\app"
try { Invoke-Tool 'Flutterの準備' { flutter --no-version-check pub get } } finally { Pop-Location }
Write-Output '準備ができました。'
