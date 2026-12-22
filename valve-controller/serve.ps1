# Minimal static file server for the valve-controller page — no dependencies.
# Used by serve.bat / "Start Valve Controller.bat" when Python is not installed.
# Serves this folder on http://127.0.0.1:<Port>/ (loopback only).
#   powershell -NoProfile -ExecutionPolicy Bypass -File serve.ps1 [-Port 8765] [-Root <dir>]
param(
  [int]$Port = 8765,
  [string]$Root = $(if (Test-Path (Join-Path $PSScriptRoot 'web\index.html')) { Join-Path $PSScriptRoot 'web' } else { $PSScriptRoot })
)
$ErrorActionPreference = 'Stop'
$rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\')
try {
  $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $Port)
  $listener.Start()
} catch {
  Write-Host "Could not start the local server on http://127.0.0.1:$Port/ - is the port already in use? ($($_.Exception.Message))"
  Start-Sleep -Seconds 8
  exit 1
}
Write-Host "Valve Controller page: http://127.0.0.1:$Port/   (Ctrl+C to stop)"

$mime = @{
  '.html' = 'text/html; charset=utf-8'
  '.js'   = 'text/javascript; charset=utf-8'
  '.css'  = 'text/css; charset=utf-8'
  '.png'  = 'image/png'
  '.ico'  = 'image/x-icon'
  '.txt'  = 'text/plain; charset=utf-8'
}

while ($true) {
  $client = $listener.AcceptTcpClient()
  try {
    $client.ReceiveTimeout = 2000
    $client.SendTimeout = 5000
    $stream = $client.GetStream()
    $reader = New-Object IO.StreamReader($stream, [Text.Encoding]::ASCII, $false, 1024, $true)
    $requestLine = $reader.ReadLine()
    if ($requestLine) {
      while ($true) { $h = $reader.ReadLine(); if ([string]::IsNullOrEmpty($h)) { break } }
      $parts = $requestLine.Split(' ')
      $method = $parts[0]
      $target = $parts[1]
      $path = $target.Split('?')[0]
      if ($path -eq '/') { $path = '/index.html' }
      $rel = [Uri]::UnescapeDataString($path.TrimStart('/'))
      $full = [IO.Path]::GetFullPath((Join-Path $rootFull $rel))

      $status = '404 Not Found'
      $ctype  = 'text/plain; charset=utf-8'
      $body   = [Text.Encoding]::UTF8.GetBytes('Not found')
      $inside = $full.StartsWith($rootFull + '\', [StringComparison]::OrdinalIgnoreCase)

      if (-not $inside -or -not (Test-Path -LiteralPath $full -PathType Leaf)) {
        # keep 404
      } elseif ($method -ne 'GET' -and $method -ne 'HEAD') {
        $status = '405 Method Not Allowed'
        $body   = [Text.Encoding]::UTF8.GetBytes('Method not allowed')
      } else {
        $status = '200 OK'
        $body   = [IO.File]::ReadAllBytes($full)
        $ext    = [IO.Path]::GetExtension($full).ToLowerInvariant()
        if ($mime.ContainsKey($ext)) { $ctype = $mime[$ext] } else { $ctype = 'application/octet-stream' }
      }
      $headText = "HTTP/1.1 $status`r`nContent-Type: $ctype`r`nContent-Length: $($body.Length)`r`nCache-Control: no-store`r`nConnection: close`r`n`r`n"
      $head = [Text.Encoding]::ASCII.GetBytes($headText)
      $stream.Write($head, 0, $head.Length)
      if ($method -ne 'HEAD') { $stream.Write($body, 0, $body.Length) }
      $stream.Flush()
    }
    $reader.Close()
  } catch {
    # ignore malformed or closed client connections, keep serving
  } finally {
    $client.Close()
  }
}
