<#
.SYNOPSIS
    Revisa um CSV antes de importar no Cherwell e, com -Fix, grava uma cópia corrigida.

.DESCRIPTION
    ATENÇÃO: script genérico, APENAS PARA TESTE E ESTUDO. Revise e adapte antes de qualquer uso em produção.

    Confere os problemas que costumam estragar a importação de CSV no Cherwell
    (Banco de dados > Importar dados, ou item agendado "Importar arquivo CSV"):
        - codificação (acentos e cedilha) e texto já corrompido ("manutenÃ§Ã£o")
        - separador diferente do esperado (o Excel em pt-BR salva com ";")
        - linhas com número de colunas diferente do cabeçalho (separador solto no texto)
        - aspas abertas sem fechar
        - linhas vazias e espaços sobrando
        - colunas obrigatórias ausentes ou vazias
        - valores repetidos na coluna-chave
        - textos maiores que o limite do campo

    O arquivo original nunca é alterado. Com -Fix, uma cópia é gravada em UTF-8 com BOM, usando o
    separador esperado (-Delimiter, padrão vírgula), todos os campos entre aspas, sem linhas vazias,
    sem espaços sobrando e com os acentos corrompidos recuperados quando possível. A cópia é revisada
    de novo no final. O que depende de decisão (duplicados, campos vazios, linhas tortas, textos longos)
    só é apontado.

    Códigos de saída:
        0 = pode importar
        1 = só avisos
        2 = erros (ou arquivo não encontrado)

.EXAMPLE
    Só revisar o arquivo de exemplo:
    .\cherwell-csv-check.ps1 -InputPath .\exemplos\catalogo_com_erros.csv -KeyColumn "Subcategoria" -RequiredColumns "Serviço","Subcategoria","Equipe" -MaxFieldLength 100

.EXAMPLE
    Revisar e gravar a cópia corrigida (exemplos\catalogo_com_erros_corrigido.csv):
    .\cherwell-csv-check.ps1 -InputPath .\exemplos\catalogo_com_erros.csv -KeyColumn "Subcategoria" -RequiredColumns "Serviço","Subcategoria","Equipe" -MaxFieldLength 100 -Fix
#>

# Os parâmetros abaixo são usados dentro das funções; o analisador não enxerga isso.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute("PSReviewUnusedParameter", "")]
param(
    [Parameter(Mandatory = $true)]
    [string]$InputPath,

    # Coluna que identifica cada linha (ex.: "Subcategoria", "IncidentID"). Vazio = não checa duplicados.
    [string]$KeyColumn = "",

    # Colunas que não podem faltar nem ficar vazias. Aceita "A","B" ou "A,B".
    [string[]]$RequiredColumns = @(),

    # Tamanho máximo de cada campo (o padrão de campo texto do Cherwell é 200). 0 = não checa.
    [int]$MaxFieldLength = 0,

    # Separador que o Cherwell vai usar na importação.
    [ValidateLength(1, 1)]
    [string]$Delimiter = ",",

    # Grava uma cópia corrigida. O original nunca é alterado.
    [switch]$Fix,

    # Caminho da cópia corrigida. Padrão: <nome>_corrigido.csv na mesma pasta.
    [string]$OutputPath = "",

    # Quantos exemplos mostrar por tipo de problema.
    [int]$MaxExamples = 5
)

# ---------------------------------------------------------------------------
# Funções auxiliares
# ---------------------------------------------------------------------------

# Padrões comuns de texto UTF-8 interpretado incorretamente como Windows-1252.
# cspell:ignore mojibake
[Diagnostics.CodeAnalysis.SuppressMessageAttribute("PSUseDeclaredVarsMoreThanAssignments", "mojibakePattern", Justification = "Usada pelas funções de validação e correção.")]
$mojibakePattern = '(?:Ã[\u0080-\u00BF\u0152\u0153\u0160\u0161\u017D\u0192\u02C6\u2013\u2014\u2018-\u201A\u201C-\u201E\u2020-\u2022\u2026\u2030\u2039\u203A\u20AC\u2122]|Â[\u0080-\u00BF]|â€[™œžŸ]|ðŸ)'

function Read-CsvFile {
    param([string]$Path)

    $bytes = [System.IO.File]::ReadAllBytes($Path)

    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        return @{ Text = [System.Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3); Encoding = "UTF-8 com BOM" }
    }

    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        return @{ Text = [System.Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2); Encoding = "UTF-16" }
    }

    try {
        # Decodificador estrito: falha se o arquivo não for UTF-8 válido.
        $strictUtf8 = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false, $true
        return @{ Text = $strictUtf8.GetString($bytes); Encoding = "UTF-8 sem BOM" }
    }
    catch {
        return @{ Text = [System.Text.Encoding]::GetEncoding(1252).GetString($bytes); Encoding = "ANSI (Windows-1252)" }
    }
}

function Get-DelimiterCount {
    param([string]$Line, [char]$Candidate)

    $count = 0
    $inQuotes = $false

    foreach ($character in $Line.ToCharArray()) {
        if ($character -eq [char]'"') {
            $inQuotes = -not $inQuotes
        }
        elseif (-not $inQuotes -and $character -eq $Candidate) {
            $count++
        }
    }

    return $count
}

function ConvertFrom-CsvText {
    # Parser próprio para saber a linha de cada registro (campos entre aspas podem ter quebra de linha).
    param([string]$Text, [char]$Separator)

    $quote = [char]'"'
    $carriageReturn = [char]13
    $lineFeed = [char]10

    $records = New-Object System.Collections.Generic.List[object]
    $fields = New-Object System.Collections.Generic.List[string]
    $fieldText = New-Object System.Text.StringBuilder
    $inQuotes = $false
    $currentLine = 1
    $recordStartLine = 1
    $index = 0

    while ($index -lt $Text.Length) {
        $character = $Text[$index]

        if ($inQuotes) {
            if ($character -eq $quote) {
                if ($index + 1 -lt $Text.Length -and $Text[$index + 1] -eq $quote) {
                    [void]$fieldText.Append($quote)
                    $index += 2
                    continue
                }

                $inQuotes = $false
            }
            else {
                if ($character -eq $lineFeed) { $currentLine++ }
                [void]$fieldText.Append($character)
            }
        }
        elseif ($character -eq $quote) {
            $inQuotes = $true
        }
        elseif ($character -eq $Separator) {
            $fields.Add($fieldText.ToString())
            [void]$fieldText.Clear()
        }
        elseif ($character -eq $lineFeed) {
            $fields.Add($fieldText.ToString())
            [void]$fieldText.Clear()
            $records.Add([PSCustomObject]@{ Line = $recordStartLine; Fields = $fields.ToArray() })
            $fields.Clear()
            $currentLine++
            $recordStartLine = $currentLine
        }
        elseif ($character -ne $carriageReturn) {
            [void]$fieldText.Append($character)
        }

        $index++
    }

    if ($fieldText.Length -gt 0 -or $fields.Count -gt 0) {
        $fields.Add($fieldText.ToString())
        $records.Add([PSCustomObject]@{ Line = $recordStartLine; Fields = $fields.ToArray() })
    }

    $unclosedLine = 0

    if ($inQuotes) {
        $unclosedLine = $recordStartLine
    }

    return [PSCustomObject]@{ Records = $records; UnclosedQuoteLine = $unclosedLine }
}

function Repair-CorruptedEncodingText {
    param([string]$Text)

    if ($Text -cnotmatch $mojibakePattern) {
        return $Text
    }

    # Só corrige padrões típicos de UTF-8 (acentuação latina / português) lido como Windows-1252.
    # Sequências atípicas são preservadas para evitar alterar nomes próprios externos.
    $knownMojibakePattern = '(?:Ã[\u00A0-\u00A5\u00A7-\u00AF\u00B2-\u00B6\u00B9-\u00BC\u0081\u008D\u008F\u0152\u0153\u0160\u0161\u017D\u0192\u02C6\u2013\u2019\u201A\u201C-\u201E\u2021\u2022\u2026\u2030\u2039\u203A\u20AC\u2122]|Â[\u00AA\u00B0\u00BA])'
    if ($Text -cnotmatch $knownMojibakePattern) {
        return $Text
    }

    try {
        # .NET (PowerShell 7+) may require the code-page provider for Windows-1252.
        $providerType = [System.Type]::GetType('System.Text.CodePagesEncodingProvider, System.Text.Encoding.CodePages', $false)
        if ($null -ne $providerType) {
            $provider = $providerType.GetProperty('Instance').GetValue($null, $null)
            [System.Text.Encoding]::RegisterProvider($provider)
        }

        # Strict fallbacks prevent silently replacing characters that cannot be converted.
        $windows1252 = [System.Text.Encoding]::GetEncoding(
            1252,
            [System.Text.EncoderFallback]::ExceptionFallback,
            [System.Text.DecoderFallback]::ExceptionFallback
        )
        $strictUtf8 = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false, $true
        $repairedText = $strictUtf8.GetString($windows1252.GetBytes($Text))
    }
    catch {
        return $Text
    }

    if ([string]::IsNullOrEmpty($repairedText) -or
        $repairedText.Contains([string][char]0xFFFD) -or
        $repairedText -cmatch $mojibakePattern) {
        return $Text
    }

    # Não substitui texto que, após a conversão, não contém nenhuma letra latina
    # acentuada ou o caractere português típico. Isso evita correções de nomes externos.
    if ($repairedText -notmatch '[áàâãäåçéèêëíìîïóòôõöúùûüÁÀÂÃÄÅÇÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜºª°]') {
        return $Text
    }

    return $repairedText
}

function Test-CsvText {
    param([string]$Text, [string]$EncodingName)

    $issues = New-Object System.Collections.Generic.List[object]

    function Add-Issue {
        param([string]$Level, [string]$Category, [bool]$Fixable, [string]$Detail)
        $issues.Add([PSCustomObject]@{ Level = $Level; Category = $Category; Fixable = $Fixable; Detail = $Detail })
    }

    $result = [PSCustomObject]@{
        Issues        = $issues
        Header        = @()
        DataRecords   = @()
        Delimiter     = $Delimiter
        Encoding      = $EncodingName
    }

    if ([string]::IsNullOrWhiteSpace($Text)) {
        Add-Issue "Erro" "Arquivo vazio" $false "o arquivo não tem nenhuma linha"
        return $result
    }

    # 1) Codificação
    if ($Text -match '[^\x00-\x7F]') {
        if ($EncodingName -like "ANSI*") {
            Add-Issue "Aviso" "Codificação ANSI: acentos podem quebrar na importação" $true "arquivo em $EncodingName"
        }
        elseif ($EncodingName -eq "UTF-16") {
            Add-Issue "Aviso" "Codificação UTF-16 (""Texto Unicode"" do Excel)" $true "arquivo em UTF-16"
        }
    }

    # 2) Separador (conta só no cabeçalho, fora de aspas)
    $headerLine = ($Text -split "`n", 2)[0]
    $candidates = @(",", ";", "`t")
    $detectedDelimiter = $Delimiter
    $bestCount = 0

    foreach ($candidate in $candidates) {
        $candidateCount = Get-DelimiterCount -Line $headerLine -Candidate $candidate

        if ($candidateCount -gt $bestCount) {
            $bestCount = $candidateCount
            $detectedDelimiter = $candidate
        }
    }

    if ($detectedDelimiter -ne $Delimiter) {
        $shownDelimiter = $detectedDelimiter -replace "`t", "TAB"
        Add-Issue "Erro" "Separador diferente do esperado" $true "o arquivo usa ""$shownDelimiter""; a importação espera ""$Delimiter"""
    }

    $result.Delimiter = $detectedDelimiter

    # 3) Leitura dos registros
    $parsed = ConvertFrom-CsvText -Text $Text -Separator $detectedDelimiter

    if ($parsed.UnclosedQuoteLine -gt 0) {
        Add-Issue "Erro" "Aspas abertas sem fechar" $false "a partir da linha $($parsed.UnclosedQuoteLine)"
    }

    $headerRecord = $parsed.Records[0]
    $headerNames = @($headerRecord.Fields | ForEach-Object { $_.Trim() })
    $result.Header = $headerNames

    for ($columnIndex = 0; $columnIndex -lt $headerNames.Count; $columnIndex++) {
        if ([string]::IsNullOrWhiteSpace($headerNames[$columnIndex])) {
            Add-Issue "Erro" "Coluna sem nome no cabeçalho" $false "coluna $($columnIndex + 1)"
        }
    }

    $duplicateHeaders = @($headerNames | Where-Object { $_ -ne "" } | Group-Object | Where-Object { $_.Count -gt 1 })

    foreach ($duplicateHeader in $duplicateHeaders) {
        Add-Issue "Erro" "Coluna repetida no cabeçalho" $false """$($duplicateHeader.Name)"" aparece $($duplicateHeader.Count) vezes"
    }

    $expectedColumns = $headerNames.Count
    $dataRecords = New-Object System.Collections.Generic.List[object]

    for ($recordIndex = 1; $recordIndex -lt $parsed.Records.Count; $recordIndex++) {
        $record = $parsed.Records[$recordIndex]

        if (@($record.Fields | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count -eq 0) {
            Add-Issue "Aviso" "Linha vazia" $true "linha $($record.Line)"
            continue
        }

        $dataRecords.Add($record)

        if ($record.Fields.Count -ne $expectedColumns) {
            Add-Issue "Erro" "Linha com número de colunas diferente do cabeçalho" $false "linha $($record.Line): $($record.Fields.Count) colunas, esperado $expectedColumns (separador solto no texto?)"
        }

        $fieldLimit = [math]::Min($record.Fields.Count, $expectedColumns)

        for ($columnIndex = 0; $columnIndex -lt $fieldLimit; $columnIndex++) {
            $fieldValue = $record.Fields[$columnIndex]
            $columnName = $headerNames[$columnIndex]

            if ($fieldValue -ne $fieldValue.Trim() -and $fieldValue.Trim() -ne "") {
                Add-Issue "Aviso" "Espaços sobrando no começo ou no fim" $true "linha $($record.Line), coluna ""$columnName"""
            }

            if ($fieldValue -cmatch $mojibakePattern) {
                $canRepair = (Repair-CorruptedEncodingText -Text $fieldValue) -ne $fieldValue

                if ($canRepair) {
                    Add-Issue "Aviso" "Acento já corrompido no texto" $true "linha $($record.Line), coluna ""$columnName"": ""$($fieldValue.Trim())"""
                }
                else {
                    Add-Issue "Aviso" "Acento já corrompido no texto (corrigir à mão)" $false "linha $($record.Line), coluna ""$columnName"": ""$($fieldValue.Trim())"""
                }
            }

            if ($MaxFieldLength -gt 0 -and $fieldValue.Trim().Length -gt $MaxFieldLength) {
                Add-Issue "Aviso" "Texto maior que $MaxFieldLength caracteres" $false "linha $($record.Line), coluna ""$columnName"": $($fieldValue.Trim().Length) caracteres"
            }
        }
    }

    $result.DataRecords = $dataRecords.ToArray()

    if ($dataRecords.Count -eq 0) {
        Add-Issue "Aviso" "Sem linhas de dados" $false "o arquivo só tem o cabeçalho"
    }

    # 4) Colunas obrigatórias
    foreach ($requiredColumn in $requiredColumnList) {
        $columnIndex = [array]::IndexOf($headerNames, $requiredColumn)

        if ($columnIndex -lt 0) {
            Add-Issue "Erro" "Coluna obrigatória ausente" $false """$requiredColumn"" não está no cabeçalho"
            continue
        }

        foreach ($record in $dataRecords) {
            if ($columnIndex -ge $record.Fields.Count -or [string]::IsNullOrWhiteSpace($record.Fields[$columnIndex])) {
                Add-Issue "Erro" "Campo obrigatório vazio" $false "linha $($record.Line), coluna ""$requiredColumn"""
            }
        }
    }

    # 5) Duplicados na coluna-chave (sem diferenciar maiúsculas, ignorando espaços nas pontas)
    if (-not [string]::IsNullOrWhiteSpace($KeyColumn)) {
        $keyIndex = [array]::IndexOf($headerNames, $KeyColumn)

        if ($keyIndex -lt 0) {
            Add-Issue "Erro" "Coluna-chave ausente" $false """$KeyColumn"" não está no cabeçalho"
        }
        else {
            $linesByKey = @{}

            foreach ($record in $dataRecords) {
                if ($keyIndex -ge $record.Fields.Count) { continue }

                $keyValue = $record.Fields[$keyIndex].Trim()

                if ($keyValue -eq "") { continue }

                if (-not $linesByKey.ContainsKey($keyValue)) {
                    $linesByKey[$keyValue] = New-Object System.Collections.Generic.List[int]
                }

                $linesByKey[$keyValue].Add($record.Line)
            }

            foreach ($keyValue in ($linesByKey.Keys | Sort-Object)) {
                if ($linesByKey[$keyValue].Count -gt 1) {
                    Add-Issue "Aviso" "Valor repetido na coluna-chave ""$KeyColumn""" $false """$keyValue"" nas linhas $($linesByKey[$keyValue] -join ', ')"
                }
            }
        }
    }

    return $result
}

function Write-CsvReport {
    param($CheckResult, [string]$Title, [string]$Path)

    $issues = $CheckResult.Issues
    $errorCount = @($issues | Where-Object { $_.Level -eq "Erro" }).Count
    $warningCount = @($issues | Where-Object { $_.Level -eq "Aviso" }).Count
    $shownDelimiter = $CheckResult.Delimiter -replace "`t", "TAB"

    Write-Output ""
    Write-Output "=== $Title ==="
    Write-Output "Arquivo:     $Path"
    Write-Output "Codificação: $($CheckResult.Encoding)"
    Write-Output "Separador:   ""$shownDelimiter"""
    Write-Output "Colunas:     $($CheckResult.Header.Count) ($($CheckResult.Header -join ', '))"
    Write-Output "Linhas:      $($CheckResult.DataRecords.Count) de dados"

    foreach ($level in @("Erro", "Aviso")) {
        $categoryGroups = @($issues | Where-Object { $_.Level -eq $level } | Group-Object -Property Category)

        foreach ($categoryGroup in $categoryGroups) {
            $tag = if ($level -eq "Erro") { "[ERRO] " } else { "[AVISO]" }
            $fixNote = if ($categoryGroup.Group[0].Fixable) { " — o -Fix corrige" } else { "" }

            Write-Output ""
            Write-Output "$tag $($categoryGroup.Name) ($($categoryGroup.Count))$fixNote"

            $categoryGroup.Group | Select-Object -First $MaxExamples | ForEach-Object {
                Write-Output "        $($_.Detail)"
            }

            if ($categoryGroup.Count -gt $MaxExamples) {
                Write-Output "        ... e mais $($categoryGroup.Count - $MaxExamples)"
            }
        }
    }

    Write-Output ""

    if ($errorCount -gt 0) {
        Write-Output "Resultado: $errorCount erro(s) e $warningCount aviso(s). Não importe antes de corrigir os erros."
    }
    elseif ($warningCount -gt 0) {
        Write-Output "Resultado: nenhum erro e $warningCount aviso(s). Confira os avisos antes de importar."
    }
    else {
        Write-Output "Resultado: nenhum problema encontrado. Pode importar."
    }
}

function Get-CsvExitCode {
    # Separado do relatório: em PowerShell, tudo o que a função escreve vira retorno dela.
    param($CheckResult)

    if (@($CheckResult.Issues | Where-Object { $_.Level -eq "Erro" }).Count -gt 0) { return 2 }
    if ($CheckResult.Issues.Count -gt 0) { return 1 }
    return 0
}

# ---------------------------------------------------------------------------
# Execução
# ---------------------------------------------------------------------------

if (-not (Test-Path -Path $InputPath -PathType Leaf)) {
    Write-Output "Arquivo não encontrado: $InputPath"
    exit 2
}

$inputFullPath = (Resolve-Path -Path $InputPath).Path

# Com "powershell -File", -RequiredColumns "A","B" chega como um texto só ("A,B").
$requiredColumnList = @(
    $RequiredColumns |
        ForEach-Object { $_ -split "," } |
        ForEach-Object { $_.Trim() } |
        Where-Object { $_ -ne "" }
)

$fileContent = Read-CsvFile -Path $inputFullPath
$firstCheck = Test-CsvText -Text $fileContent.Text -EncodingName $fileContent.Encoding
Write-CsvReport -CheckResult $firstCheck -Title "Revisão" -Path $inputFullPath
$exitCode = Get-CsvExitCode -CheckResult $firstCheck

if ($Fix) {
    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $inputFolder = Split-Path -Path $inputFullPath -Parent
        $inputBaseName = [System.IO.Path]::GetFileNameWithoutExtension($inputFullPath)
        $OutputPath = Join-Path -Path $inputFolder -ChildPath "${inputBaseName}_corrigido.csv"
    }

    $outputFullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)

    if ($outputFullPath -eq $inputFullPath) {
        Write-Output "O -OutputPath não pode ser o próprio arquivo de entrada: o original nunca é alterado."
        exit 2
    }

    if (@($firstCheck.Header).Count -eq 0) {
        Write-Output "Nada para corrigir: o arquivo não tem cabeçalho."
        exit 2
    }

    $quote = '"'
    $lineList = New-Object System.Collections.Generic.List[string]
    $allRecords = @(, $firstCheck.Header) + @($firstCheck.DataRecords | ForEach-Object { , $_.Fields })

    foreach ($recordFields in $allRecords) {
        $quotedFields = foreach ($fieldValue in $recordFields) {
            $cleanValue = Repair-CorruptedEncodingText -Text $fieldValue.Trim()
            $quote + $cleanValue.Replace($quote, $quote + $quote) + $quote
        }

        $lineList.Add(($quotedFields -join $Delimiter))
    }

    $outputFolder = Split-Path -Path $outputFullPath -Parent

    if (-not (Test-Path -Path $outputFolder)) {
        New-Item -Path $outputFolder -ItemType Directory -Force | Out-Null
    }

    $utf8WithBom = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $true
    [System.IO.File]::WriteAllText($outputFullPath, ($lineList -join "`r`n") + "`r`n", $utf8WithBom)

    Write-Output "Cópia corrigida gravada em: $outputFullPath"

    $fixedContent = Read-CsvFile -Path $outputFullPath
    $secondCheck = Test-CsvText -Text $fixedContent.Text -EncodingName $fixedContent.Encoding
    Write-CsvReport -CheckResult $secondCheck -Title "Revisão da cópia corrigida (o que ainda depende de você)" -Path $outputFullPath
    $exitCode = Get-CsvExitCode -CheckResult $secondCheck
}

exit $exitCode
