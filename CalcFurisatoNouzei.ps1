<#
    ふるさと納税 控除上限額を求めるスクリプト（個人事業主向け）

    ■ 入力項目
      - 年間売上（事業収入）
      - 年間経費
      - 青色申告特別控除額
      - その他の所得（給与など）があれば
      - 所得控除額（所得税用）
      - 所得控除額（住民税用）

    ■ 前提・注意
      - 2025 年時点の税率・計算式で実装
      - 所得税率は国税庁タックスアンサー No.2260 の速算表に基づく
      - 住民税は松戸市想定：市民税 6% + 県民税 4% = 合計 10%（所得割）
      - 住民税所得割額の計算は「課税所得 × 10%」で概算
        （調整控除・各種税額控除はここでは無視しているため、実際の通知書と
          数千円程度ずれる可能性があります）
      - ふるさと納税の上限額は下記の一般的な式を使用
          X ＝ 住民税所得割額×20％÷（90％－所得税率×1.021）＋ 2,000 円
        （住民税所得割額の 20% が特例控除の上限になることに基づく）

    ■ 法改正対応
      - 所得税の速算表は Get-IncomeTaxBracket2025 内の $brackets を修正
      - 住民税（松戸市）の税率は Get-MatsudoResidentTaxRate 内の定数を修正
#>

#region 税率・税額計算用の関数

function Get-IncomeTaxBracket2025 {
    <#
        課税所得金額から、所得税率と控除額を返す（復興特別所得税は別計算）

        速算表（課税される所得金額 / 税率 / 控除額）
          1,000円 ～ 1,949,000円     5%   控除額 0円
          1,950,000円 ～ 3,299,000円 10%  控除額 97,500円
          3,300,000円 ～ 6,949,000円 20%  控除額 427,500円
          6,950,000円 ～ 8,999,000円 23%  控除額 636,000円
          9,000,000円 ～ 17,999,000円 33% 控除額 1,536,000円
          18,000,000円 ～ 39,999,000円 40% 控除額 2,796,000円
          40,000,000円 以上           45% 控除額 4,796,000円
    #>
    param(
        [decimal]$TaxableIncome
    )

    # 0 以下の場合は税率 0% / 控除 0 とする
    if ($TaxableIncome -le 0) {
        return [pscustomobject]@{
            Rate      = 0.0m
            Deduction = 0m
        }
    }

    $brackets = @(
        [pscustomobject]@{ Min =     0m;      Max = 1949000m; Rate = 0.05m; Deduction =      0m }
        [pscustomobject]@{ Min = 1950000m;    Max = 3299000m; Rate = 0.10m; Deduction =  97500m }
        [pscustomobject]@{ Min = 3300000m;    Max = 6949000m; Rate = 0.20m; Deduction = 427500m }
        [pscustomobject]@{ Min = 6950000m;    Max = 8999000m; Rate = 0.23m; Deduction = 636000m }
        [pscustomobject]@{ Min = 9000000m;    Max = 17999000m; Rate = 0.33m; Deduction =1536000m }
        [pscustomobject]@{ Min =18000000m;    Max = 39999000m; Rate = 0.40m; Deduction =2796000m }
        [pscustomobject]@{ Min =40000000m;    Max = [decimal]::MaxValue; Rate = 0.45m; Deduction =4796000m }
    )

    $b = $brackets | Where-Object {
        $TaxableIncome -ge $_.Min -and $TaxableIncome -le $_.Max
    } | Select-Object -First 1

    if (-not $b) {
        # 念のため（理論上はここには来ない）
        $b = $brackets[-1]
    }

    return $b
}

function Get-MatsudoResidentTaxRate {
    <#
        松戸市の個人住民税（所得割）の税率を返す
        市民税 6% + 県民税 4% = 合計 10%
    #>
    [pscustomobject]@{
        CityRate    = 0.06m
        PrefRate    = 0.04m
        TotalRate   = 0.10m
    }
}

function Get-FurusatoNozeiLimit2025 {
    <#
        ふるさと納税の「控除上限額（寄附上限額）」を計算する

        入力：
          - 課税所得（所得税用）     : TaxableIncomeForIncomeTax
          - 課税所得（住民税用）     : TaxableIncomeForResidentTax

        手順：
          1. 課税所得（所得税用）から所得税率を決定
          2. 課税所得（住民税用）× 住民税率(10%) で 住民税所得割額 を概算
          3. X ＝ 住民税所得割額×20％÷（90％－所得税率×1.021）＋ 2,000円
    #>
    param(
        [Parameter(Mandatory)]
        [decimal]$TaxableIncomeForIncomeTax,

        [Parameter(Mandatory)]
        [decimal]$TaxableIncomeForResidentTax
    )

    # 1. 所得税率
    $itBracket = Get-IncomeTaxBracket2025 -TaxableIncome $TaxableIncomeForIncomeTax
    $incomeTaxRate = $itBracket.Rate               # 例：0.10m
    $incomeTaxRateWithReconstruction = $incomeTaxRate * 1.021m  # 復興特別所得税を加味

    # 2. 住民税所得割額（松戸市：10%）
    $residentRate = (Get-MatsudoResidentTaxRate).TotalRate
    $residentIncomeTaxAmount = [math]::Floor($TaxableIncomeForResidentTax * $residentRate)

    # 3. ふるさと納税の上限額 X
    $denominator = 0.90m - $incomeTaxRateWithReconstruction
    if ($denominator -le 0) {
        throw "所得税率が高すぎるため計算式の分母が 0 以下になりました。計算できません。"
    }

    $limit = $residentIncomeTaxAmount * 0.20m / $denominator + 2000m

    # 円未満切り捨て
    return [math]::Floor($limit)
}

#endregion

#region メイン処理（ユーザー入力）

Write-Host "=== 個人事業主向け ふるさと納税 控除上限額 計算ツール (2025 年版) ===" -ForegroundColor Cyan
Write-Host ""

# 売上・経費・青色申告特別控除
$sales = [decimal](Read-Host "年間の売上（事業収入）を入力してください（円）")
$expenses = [decimal](Read-Host "年間の経費を入力してください（円）")
$blueDeduction = [decimal](Read-Host "青色申告特別控除額を入力してください（円） ※650,000 / 550,000 / 100,000 など")

# その他の所得
$otherIncome = [decimal](Read-Host "事業以外のその他の所得（給与所得など）があれば入力してください（なければ 0）")

# 所得控除（所得税・住民税）
$incomeDeductions_IT = [decimal](Read-Host "所得控除額（所得税用）を入力してください（円）※基礎控除、社会保険料控除等の合計")
$incomeDeductions_Resident = [decimal](Read-Host "所得控除額（住民税用）を入力してください（円・不明なら所得税用と同額で可）")

Write-Host ""
Write-Host "=== 計算中... ==="
Write-Host ""

# 事業所得の計算
$businessIncome = $sales - $expenses - $blueDeduction
if ($businessIncome -lt 0) {
    Write-Host "事業所得がマイナスになったため 0 として扱います。" -ForegroundColor Yellow
    $businessIncome = 0m
}

$totalIncome = $businessIncome + $otherIncome

# 課税所得の計算
$taxable_IT = $totalIncome - $incomeDeductions_IT
if ($taxable_IT -lt 0) { $taxable_IT = 0m }

$taxable_Resident = $totalIncome - $incomeDeductions_Resident
if ($taxable_Resident -lt 0) { $taxable_Resident = 0m }

# 上限額の計算
$limit = Get-FurusatoNozeiLimit2025 -TaxableIncomeForIncomeTax $taxable_IT -TaxableIncomeForResidentTax $taxable_Resident

# 所得税率も表示用に取得
$itBracket = Get-IncomeTaxBracket2025 -TaxableIncome $taxable_IT
$incomeTaxRate = $itBracket.Rate
$incomeTaxRatePercent = [math]::Round($incomeTaxRate * 100, 1)

$residentRateObj = Get-MatsudoResidentTaxRate
$residentIncomeTaxAmount = [math]::Floor($taxable_Resident * $residentRateObj.TotalRate)

#endregion

#region 結果表示

Write-Host "=== 入力内容のサマリ ==="
"{0,-25} {1,15:N0} 円" -f "事業所得（概算）:", $businessIncome
"{0,-25} {1,15:N0} 円" -f "その他の所得:", $otherIncome
"{0,-25} {1,15:N0} 円" -f "合計所得金額:", $totalIncome
"{0,-25} {1,15:N0} 円" -f "課税所得（所得税）:", $taxable_IT
"{0,-25} {1,15:N0} 円" -f "課税所得（住民税）:", $taxable_Resident
Write-Host ""

Write-Host "=== 税率等（概算） ==="
"{0,-25} {1,15:N1} ％" -f "所得税率:", $incomeTaxRatePercent
"{0,-25} {1,15:N1} ％" -f "住民税率（松戸市）:" , ($residentRateObj.TotalRate*100)
"{0,-25} {1,15:N0} 円" -f "住民税所得割額（概算）:", $residentIncomeTaxAmount
Write-Host ""

Write-Host "=== ふるさと納税の控除上限額（目安） ===" -ForegroundColor Green
"{0,-25} {1,15:N0} 円" -f "寄附上限額（目安）:", $limit
Write-Host ""
Write-Host "※上限額ちょうどまで寄附した場合の自己負担は約 2,000 円になります。" -ForegroundColor Green
Write-Host "※住民税の調整控除・税額控除等は考慮していないため、" -ForegroundColor Yellow
Write-Host "  実際の課税通知書に記載の金額とは多少異なる場合があります。" -ForegroundColor Yellow

#endregion
