Option Explicit
Dim shell, fso, folder, launcherPath, command, argument, startMinimized
Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
folder = fso.GetParentFolderName(WScript.ScriptFullName)
launcherPath = fso.BuildPath(folder, "Start-PCDisplaySwitch.ps1")
startMinimized = False
For Each argument In WScript.Arguments
    If LCase(CStr(argument)) = "--start-minimized" Then startMinimized = True
Next
command = "powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File """ & launcherPath & """"
If startMinimized Then command = command & " -StartMinimized"
shell.Run command, 0, False
