
$ErrorActionPreference = 'Continue'
$script:PassN = 0
$script:FailN = 0
function Assert-True($name, $cond) {
    if ($cond) { $script:PassN++; Write-Output ("PASS " + $name) }
    else { $script:FailN++; Write-Output ("FAIL " + $name) }
}
$content = [IO.File]::ReadAllText('d:\RPC\ops\station-bin\agent-cli.ps1', [Text.UTF8Encoding]::new($false))
$allSrc = $content
$mode = $args[0]
if ($mode -eq 'old') {
    $newLine = "    `$pmArg = if (`$readonly) { ' --permission-mode default' } else { ' --permission-mode acceptEdits' }"
    $oldLine = "    `$pmArg = if (`$readonly) { '' } else { ' --permission-mode acceptEdits' }"
    $content = $content.Replace($newLine, $oldLine)
    $allSrc = $content
}
Write-Output ("=== MODE=" + $mode + " ===")
$o42J = ([regex]::Matches($content, '\+ \$pmArg\)')).Count
Assert-True 'o42: 四处 claude argStr 拼接均带 $pmArg(站上/本地 × 首跑/resume=4)' ($o42J -eq 4)
$o42Def = "    `$pmArg = if (`$readonly) { ' --permission-mode default' } else { ' --permission-mode acceptEdits' }"
Assert-True 'o42: $pmArg 定义 readonly 显式 default(Manual) / 写型 acceptEdits' ($content.Contains($o42Def))
$o42M = [regex]::Match($content, '\$pmArg\s*=\s*if\s*\(\s*\$readonly\s*\)\s*\{\s*''(?<ro>[^'']*)''\s*\}\s*else\s*\{\s*''(?<wr>[^'']*)''\s*\}')
Assert-True 'o42: $pmArg 定义行可解析(readonly/写型两支)' $o42M.Success
if ($o42M.Success) {
    $o42Ro = $o42M.Groups['ro'].Value.Trim()
    $o42Wr = $o42M.Groups['wr'].Value.Trim()
    Assert-True "o42 反例: readonly 分支不得为 acceptEdits/bypassPermissions/空串（实测 '$o42Ro'）" ($o42Ro -notmatch 'acceptEdits|bypassPermissions' -and $o42Ro -ne '')
    Assert-True "o42 反例: 写型分支不得为 default/bypassPermissions（实测 '$o42Wr'）" ($o42Wr -notmatch '(^|\s)--permission-mode\s+(default|bypassPermissions)\b')
} else {
    Assert-True 'o42 反例: readonly 分支不得为 acceptEdits/bypassPermissions/空串（定义行不可解析）' $false
    Assert-True 'o42 反例: 写型分支不得为 default/bypassPermissions（定义行不可解析）' $false
}
# O-188: opencode 分支命令模板不得带权限实参（opencode 通道当前无权限层约束, O-204 另立小项）。
#   基线现状: `opencode run -m "$id"` 无权限实参 ⇒ 断言应绿; 先验红用注入副本验证非恒真。
$o42Oc = @(($allSrc -split "`n") | Where-Object { $_ -match '\bopencode\s+run\b' -and $_ -match '--permission-mode|--dangerously-skip-permissions|--tools' })
Assert-True "o42: opencode 分支不得带权限实参（命中 $($o42Oc.Count) 行）" ($o42Oc.Count -eq 0)

Write-Output ("O42_BLOCK pass=" + $script:PassN + " fail=" + $script:FailN)
