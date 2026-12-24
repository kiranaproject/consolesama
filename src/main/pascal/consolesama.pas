// consolesama.pas — a MATE Terminal-style console for the Floria Toolkit
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

program consolesama;

uses
  Classes, SysUtils,
  Floria.Toolkit,
  ConsoleSama.Window;

var
  MainWindow: TConsoleSamaWindow;

function DebugRequested(): Boolean;
var
  i: Int32;
begin
  for i := 1 to ParamCount() do
    if (ParamStr(i) = '--debug') or (ParamStr(i) = '-d') then
      Exit(True);
  Result := False;
end;

begin
  MainWindow := TConsoleSamaWindow.Create(DebugRequested());
  try
    MainWindow.Show();
    FtApp().Run();
  finally
    if MainWindow <> nil then
    begin
      MainWindow.Close();
      MainWindow := nil;
    end;
  end;
end.
