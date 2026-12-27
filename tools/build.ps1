# 配る形とzipを作る。Flutterのアプリ、同梱するPython、engine、説明、ライセンスを並べる。
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$dist = "$root\dist\ScreenCaptureBinder"
$env:PUB_CACHE = "$root\runtime\pub-cache"
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'  # 利用状況を外部へ送らせない

Push-Location "$root\app"
try {
    flutter --no-version-check build windows --release --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Flutterのビルドに失敗しました' }
} finally { Pop-Location }

# 前に作ったものが混ざらないよう、作り直す
if (Test-Path "$root\dist") { Remove-Item "$root\dist" -Recurse -Force }

function Copy-Folder([string]$from, [string]$to, [string[]]$options) {
    robocopy $from $to /E /MT:8 /NFL /NDL /NJH /NJS /NP @options | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "$from のコピーに失敗しました（robocopy $LASTEXITCODE）" }
    $global:LASTEXITCODE = 0
}

# native_assets.json は、Flutterのテストが作る中身のない一覧で、前のものが残ることがある。アプリは使わない
Copy-Folder "$root\app\build\windows\x64\runner\Release" $dist @('/XF', 'native_assets.json')
Copy-Folder "$root\engine" "$dist\engine" @('/XD', 'tests', '__pycache__', '/XF', 'requirements*.txt')
# 使わないものは同梱しない: 説明書、開発用、テスト、導入の道具、暗号化した通信、データベース、動画、comtypesが開発中に作るもの
Copy-Folder "$root\runtime\python" "$dist\python" @(
    '/XD', 'Doc', 'include', 'libs', 'Scripts', 'test', 'tests', 'idlelib', 'ensurepip', 'turtledemo', 'pip', 'pip-*', '__pycache__'
    "$root\runtime\python\Lib\site-packages\comtypes\gen"
    '/XF', '*.pdb', '*.lib', '_ssl.pyd', 'libssl-3.dll', '_hashlib.pyd', 'libcrypto-3.dll', '_sqlite3.pyd', 'sqlite3.dll'
    'opencv_videoio_ffmpeg*.dll', 'onnxruntime.dll')
# onnxruntimeは、モデルを動かす部分だけを使う。モデルを作る、変える道具は外す
foreach ($name in 'backend', 'datasets', 'quantization', 'tools', 'transformers') {
    Remove-Item "$dist\python\Lib\site-packages\onnxruntime\$name" -Recurse
}
Copy-Folder "$root\runtime\models" "$dist\models" @('/XF', '*LICENSE*')

# 開発の道具がないPCには、C++の部品がないことがある。Visual Studioの、再配布できるものを同梱する
$studio = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -property installationPath
$redist = Get-ChildItem "$studio\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -Directory |
    Sort-Object { [version]$_.Parent.Parent.Name } | Select-Object -Last 1
if ($null -eq $redist) { throw 'Visual Studioの、再配布できるC++の部品が見つかりません' }
Copy-Item "$redist\msvcp140.dll", "$redist\vcruntime140.dll", "$redist\vcruntime140_1.dll" $dist
Copy-Item "$redist\msvcp140.dll", "$redist\msvcp140_1.dll" "$dist\python"  # 文字の読み取りの部品が使う
Copy-Item "$($redist.Parent.FullName)\Microsoft.VC*.OpenMP\vcomp140.dll" "$dist\python"

Copy-Item "$root\docs\はじめに.txt" $dist
& "$root\runtime\python\python.exe" -E -s -X utf8 "$root\tools\licenses.py" "$root\runtime\python" "$root\runtime\models" $dist "$dist\ライセンス.txt"
if ($LASTEXITCODE -ne 0) { throw '利用条件の文に漏れがあるため、止めました' }

# 起動のたびに読み直さないよう、先に変換しておく。使う人のPCでは作らない（DSN-0169）
# -B: 変換の道具が自分で使うものを、日時を比べる形で書かせない。展開すると日時が合わず、起動のたびに変換し直すため
# -s: 作ったPCのフォルダの場所を、変換したものに残さない
& "$dist\python\python.exe" -E -s -B -m compileall -q -j 4 -s $dist --invalidation-mode unchecked-hash "$dist\python\Lib" "$dist\engine"
if ($LASTEXITCODE -ne 0) { throw 'Pythonの変換に失敗しました' }
& "$dist\python\python.exe" -E -s -B -c "import pathlib, sys; sys.exit(any(p.read_bytes()[4] != 1 for p in pathlib.Path(sys.argv[1]).rglob('*.pyc')))" $dist
if ($LASTEXITCODE -ne 0) { throw '起動のたびに変換し直すファイルが残っています' }

$version = (Select-String "$root\app\pubspec.yaml" -Pattern '^version: (.+)$').Matches[0].Groups[1].Value
$zip = "$root\dist\ScreenCaptureBinder-$version.zip"
[IO.Compression.ZipFile]::CreateFromDirectory($dist, $zip, 'Optimal', $true)
$size = [math]::Round((Get-ChildItem $dist -Recurse -File | Measure-Object Length -Sum).Sum / 1MB)
Write-Output "できました: $zip（$([math]::Round((Get-Item $zip).Length / 1MB)) MB。展開すると $size MB）"
