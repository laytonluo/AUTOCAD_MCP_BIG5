# ============================================================
# fix_autocad_mcp_big5.ps1
# 修正 autocad-mcp 繁體中文 Big5 編碼亂碼問題
#
# 使用方式 (在 autocad-mcp 資料夾開 PowerShell)：
#   powershell -ExecutionPolicy Bypass -File .\fix_autocad_mcp_big5.ps1 -RepoPath "$PWD"
#
# 修正內容：
#   1. file_ipc.py - 備援編碼 cp1252 或 big5 改為 cp950
#   2. file_ipc.py - 加入 _redecode_cjk() 函式，解析以 \u00xx 傳回的 Big5 位元組
#   3. client.py   - json.dumps 加入 ensure_ascii=False，保留中文字元
# ============================================================

param(
    [string]$RepoPath = "E:\02CODE\autocad-mcp"
)

Write-Host ""
Write-Host "======================================================"
Write-Host " AutoCAD MCP 繁體中文 Big5 編碼修正腳本"
Write-Host "======================================================"
Write-Host " Repo 路徑: $RepoPath"
Write-Host ""

# --- 確認路徑存在 ---
if (-not (Test-Path $RepoPath)) {
    Write-Host "❌ 找不到路徑: $RepoPath" -ForegroundColor Red
    Write-Host "   請確認 autocad-mcp 已 clone，並指定正確路徑。" -ForegroundColor Yellow
    exit 1
}

$fileIpc = "$RepoPath\src\autocad_mcp\backends\file_ipc.py"
$clientPy = "$RepoPath\src\autocad_mcp\client.py"

if (-not (Test-Path $fileIpc)) {
    Write-Host "❌ 找不到 file_ipc.py: $fileIpc" -ForegroundColor Red
    exit 1
}
if (-not (Test-Path $clientPy)) {
    Write-Host "❌ 找不到 client.py: $clientPy" -ForegroundColor Red
    exit 1
}

# ============================================================
# 修正 file_ipc.py — 備援編碼與 _redecode_cjk
# ============================================================

$ipcContent = Get-Content $fileIpc -Raw -Encoding UTF8
$ipcOriginal = $ipcContent

# 備援編碼 cp1252 或 big5 -> cp950 (繁體中文)
$ipcContent = $ipcContent.Replace('read_text(encoding="cp1252")', 'read_text(encoding="cp950")')
$ipcContent = $ipcContent.Replace('read_text(encoding="big5")', 'read_text(encoding="cp950")')

if ($ipcContent -match "def _redecode_cjk") {
    # 舊版腳本寫入的說明文字含 \u00xx，會讓 Python 語法錯誤，改為 raw 字串
    $ipcContent = $ipcContent -replace '(def _redecode_cjk\(obj, encoding: str = )"big5"(\):\s*)"""', '$1"cp950"$2r"""'
} else {
    $redecodeFunc = @'


def _redecode_cjk(obj, encoding: str = "cp950"):
    r"""Recursively fix strings mis-encoded as Latin-1 code-points.

    AutoCAD LISP serialises Chinese characters (Big5 bytes) as individual
    \u00xx JSON escapes. After json.loads() each byte becomes a U+00xx
    code-point. We detect such strings (any char in U+0080-U+00FF) and
    re-encode to raw bytes via latin-1, then decode with the target encoding.
    Pure ASCII strings pass through unchanged.
    """
    if isinstance(obj, str):
        if any(0x80 <= ord(c) <= 0xFF for c in obj):
            try:
                return obj.encode("latin-1").decode(encoding)
            except (UnicodeEncodeError, UnicodeDecodeError):
                return obj
        return obj
    if isinstance(obj, dict):
        return {k: _redecode_cjk(v, encoding) for k, v in obj.items()}
    if isinstance(obj, list):
        return [_redecode_cjk(i, encoding) for i in obj]
    return obj

'@

    $ipcContent = $ipcContent -replace "(log = structlog\.get_logger\(\))", ('$1' + $redecodeFunc)
    $ipcContent = $ipcContent -replace "(data = json\.loads\(text\))", ('$1' + "`n                        data = _redecode_cjk(data)")
}

# ============================================================
# 修正 client.py — ensure_ascii=False
# ============================================================

$clientContent = Get-Content $clientPy -Raw -Encoding UTF8
$clientOriginal = $clientContent

$clientContent = $clientContent.Replace(
    'json.dumps(data, default=str, separators=(",", ":"))',
    'json.dumps(data, default=str, separators=(",", ":"), ensure_ascii=False)')

# ============================================================
# 確認每一項都改得到，才寫入檔案
# ============================================================

$missing = @()
if ($ipcContent -notmatch 'read_text\(encoding="cp950"\)') { $missing += "file_ipc.py 的備援編碼" }
if ($ipcContent -notmatch 'def _redecode_cjk') { $missing += "file_ipc.py 的 _redecode_cjk 函式" }
if ($ipcContent -notmatch 'data = _redecode_cjk\(data\)') { $missing += "file_ipc.py 的 _redecode_cjk 呼叫" }
if ($clientContent -notmatch 'ensure_ascii=False') { $missing += "client.py 的 ensure_ascii=False" }

if ($missing.Count -gt 0) {
    Write-Host "❌ autocad-mcp 版本與本腳本不符，沒有修改任何檔案。找不到可修改的位置：" -ForegroundColor Red
    $missing | ForEach-Object { Write-Host "   - $_" -ForegroundColor Yellow }
    exit 1
}

if ($ipcContent -ceq $ipcOriginal) {
    Write-Host "⏭️  file_ipc.py 已修正過，略過" -ForegroundColor Cyan
} else {
    [System.IO.File]::WriteAllText($fileIpc, $ipcContent, [System.Text.Encoding]::UTF8)
    Write-Host "✅ file_ipc.py — 備援編碼 cp950 與 _redecode_cjk 已套用" -ForegroundColor Green
}

if ($clientContent -ceq $clientOriginal) {
    Write-Host "⏭️  client.py 已修正過，略過" -ForegroundColor Cyan
} else {
    [System.IO.File]::WriteAllText($clientPy, $clientContent, [System.Text.Encoding]::UTF8)
    Write-Host "✅ client.py — ensure_ascii=False 已加入" -ForegroundColor Green
}

# ============================================================
# 清除 __pycache__
# ============================================================

$caches = @(
    "$RepoPath\src\autocad_mcp\__pycache__",
    "$RepoPath\src\autocad_mcp\backends\__pycache__"
)
foreach ($cache in $caches) {
    if (Test-Path $cache) {
        Remove-Item $cache -Recurse -Force
        Write-Host "🗑️  已清除: $cache" -ForegroundColor Gray
    }
}

Write-Host ""
Write-Host "======================================================"
Write-Host " ✅ 所有修正完成！"
Write-Host "======================================================"
Write-Host ""
Write-Host " 下一步："
Write-Host "  1. 重啟 Claude Desktop"
Write-Host "  2. 在 AutoCAD 命令列執行："
Write-Host '     (load "你的路徑/autocad-mcp/lisp-code/mcp_dispatch.lsp")'
Write-Host ""
