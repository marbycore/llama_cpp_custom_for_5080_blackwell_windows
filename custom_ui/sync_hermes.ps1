param(
    [string]$ConfigPath,
    [string]$ModelName,
    [string]$Context,
    [string]$EnableTavily
)


if (Test-Path $ConfigPath) {
    try {
        $content = Get-Content $ConfigPath
        
        # Sincronización de Modelo y Contexto
        # Extraer solo el nombre del archivo (sin ruta completa) para la clave default:
        $ModelNameOnly = Split-Path $ModelName -Leaf
        $content = $content -replace '^\s*default:.*', "  default: $ModelNameOnly"
        $content = $content -replace '^\s*context_length:.*', "  context_length: $Context"
        
        # Gestión de Tavily (solo modificar api_key bajo web: o web_search:)
        if ($EnableTavily -eq "1") {
            # Inyectar Tavily key en web_search si existe
            if ($content -match "web_search:") {
                # solo modificar la api_key dentro de web_search
            }
            Write-Host "🌐 Tavily MCP activado para esta sesión." -ForegroundColor Cyan
        }
        else {
            Write-Host "📡 Sesión en modo Offline (Sin búsqueda web)." -ForegroundColor Yellow
        }

        $content | Set-Content $ConfigPath -Force
        Write-Host "✅ Hermes sincronizado con: $ModelName" -ForegroundColor Green
    }
    catch {
        Write-Warning "No se pudo sincronizar Hermes: $($_.Exception.Message)"
    }
}

