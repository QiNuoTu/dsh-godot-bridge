$ErrorActionPreference = 'Stop'
try {
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    if ($args.Count -ge 1 -and $args[0]) {
        $data = Get-Content -LiteralPath $args[0] -Raw -Encoding UTF8 | ConvertFrom-Json
    } else {
        $reader = [System.IO.StreamReader]::new([Console]::OpenStandardInput(), [System.Text.Encoding]::UTF8)
        $data = $reader.ReadToEnd() | ConvertFrom-Json
    }
    Add-Type -Path (Join-Path $PSScriptRoot 'desktop.cs')
    if ($data.cursorGuard) { $data = $data.cursorGuard }
    $code = [TestDesktop]::RunWithCursorGuard([uint32]$data.owner, $data.exe, $data.line, $data.ticket)
    exit $code
} catch {
    [Console]::Error.WriteLine('GodotBridge desktop: ' + $_.Exception.GetBaseException().Message)
    exit 2
}
