Option Explicit
Dim fso, sh, appDir, ps1, cmd, exec
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
appDir = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = appDir & "\widget.ps1"
If Not fso.FileExists(ps1) Then
  MsgBox "widget.ps1 not found:" & vbCrLf & ps1, vbCritical, "Grok Niang"
  WScript.Quit 1
End If

' Restart cleanly so a vanished/stuck instance can be recovered after login etc.
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ""Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -and $_.CommandLine -like '*widget.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }"""
sh.Run cmd, 0, True
WScript.Sleep 400

sh.CurrentDirectory = appDir
cmd = "powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & ps1 & """"
sh.Run cmd, 0, False
