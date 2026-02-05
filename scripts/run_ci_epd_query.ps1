# Define configuration values
$uri = "http://localhost:5678/webhook/ci/epd-query"

# Define artifact output directory relative to the script location
$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$artifactsDir = Join-Path $repoRoot "output"

# Define request payload
$payloadObj = @{
  countries     = "DE,IT"
  modules       = "A1-A3"
  maxENV        = 300
  maxLC         = 3000
  categoryLabel = "ready mixed concrete"
}

# Serialize payload
$payloadJson = $payloadObj | ConvertTo-Json -Compress

# Capture status code + body (also for 4xx/5xx)
function Invoke-WebhookCapture {
  param(
    [Parameter(Mandatory = $true)][string]$Uri,
    [Parameter(Mandatory = $true)][string]$JsonBody
  )

  try {
    $resp = Invoke-WebRequest -Method Post -Uri $Uri -ContentType "application/json" -Body $JsonBody -UseBasicParsing
    return @{ StatusCode = [int]$resp.StatusCode; Body = $resp.Content }
  }
  catch {
    $status = 0
    $body = $_.Exception.Message

    if ($_.Exception.Response) {
      try { $status = [int]$_.Exception.Response.StatusCode.value__ } catch { $status = 0 }
      try {
        $stream = $_.Exception.Response.GetResponseStream()
        if ($stream) {
          $reader = New-Object System.IO.StreamReader($stream)
          $body = $reader.ReadToEnd()
        }
      }
      catch {}
    }

    return @{ StatusCode = $status; Body = $body }
  }
}

# Call webhook
$result = Invoke-WebhookCapture -Uri $uri -JsonBody $payloadJson

# Parse JSON response if possible
$responseObj = $null
try { $responseObj = $result.Body | ConvertFrom-Json } catch { $responseObj = $null }

# Decide PASS/FAIL
$pass = $false
if ($responseObj -ne $null -and $responseObj.PSObject.Properties.Name -contains "pass") {
  $pass = [bool]$responseObj.pass
}
$statusText = if ($pass) { "PASS" } else { "FAIL" }

# UTC timestamps
$timestampIsoUtc = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
$timestampFileUtc = (Get-Date).ToUniversalTime().ToString("yyyyMMdd_HHmmssZ")

# Build artifact
$artifact = [ordered]@{
  timestamp  = $timestampIsoUtc
  statusCode = $result.StatusCode
  status     = $statusText
  request    = $payloadObj
  response   = $responseObj
  rawBody    = if ($responseObj -ne $null) { $null } else { $result.Body }
}

# Write artifacts
New-Item -ItemType Directory -Force $artifactsDir | Out-Null

$artifactPath = Join-Path $artifactsDir ("epd_ci_{0}_{1}.json" -f $timestampFileUtc, $statusText)
$latestPath = Join-Path $artifactsDir "latest.json"

($artifact | ConvertTo-Json -Depth 50) | Out-File -Encoding utf8 $artifactPath
($artifact | ConvertTo-Json -Depth 50) | Out-File -Encoding utf8 $latestPath

# Print summary + exit code
$matched = "n/a"
if ($responseObj -ne $null -and $responseObj.PSObject.Properties.Name -contains "matchedCount") {
  $matched = $responseObj.matchedCount
}

Write-Host ("{0} (HTTP {1}) matchedCount={2}" -f $statusText, $result.StatusCode, $matched)
Write-Host ("Artifact: {0}" -f $artifactPath)

if ($pass) { exit 0 } else { exit 1 }
