// consolesama.window.pas — application window
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit ConsoleSama.Window;

interface

uses
  Classes, SysUtils, Generics.Collections,
  Floria.DynLib,
  Floria.Toolkit, Floria.Toolkit.App, Floria.Toolkit.Types, Floria.Toolkit.FTML,
  ConsoleSama.Res, ConsoleSama.UI, ConsoleSama.Terminal, ConsoleSama.Vt, ConsoleSama.Pty, ConsoleSama.Keys;

const
  DefaultScrollBarWidth = 9;

type
  // One notebook page plus the terminal living inside it.
  TConsoleTab = class
  public
    Page: TFtWidget;
    View: TConsoleTerminalView;
    ScrollBar: TFtScrollBar;
    Title: string;
    CustomTitle: Boolean;
  end;

  TConsoleSamaWindow = class(TConsoleSamaWindowBase)
  private
    FTabs: TList<TConsoleTab>;
    FActiveIndex: Int32;
    FTabCounter: Int32;
    FLastPump: UInt64;
    FLastStatus: UInt64;
    FClosing: Boolean;
    FCleanedUp: Boolean;
    FDebugMode: Boolean;
    FInPump: Boolean;
    FPendingCloses: TList<TConsoleTerminalView>;
    FReconciling: Boolean;
    FLastDarkMode: Boolean;

    procedure Cleanup();

    procedure SetupUI();
    procedure DumpLayout(const ATag: string);
    procedure CloseTab(AIndex: Int32);
    procedure FlushPendingCloses();
    function  IndexOfTerminal(ATerminal: TConsoleTerminalView): Int32;
    procedure LayoutTabs();
    procedure UpdateStatus();
    procedure UpdateTitle();
    procedure FocusActive();
    function  HandleShortcut(Sender: TObject; AKeySym, AState: UInt32): Boolean;
    procedure HandleTerminalTitle(Sender: TObject; const ATitle: string);
    procedure HandleTerminalExit(Sender: TObject);
    procedure HandleTick(Sender: TObject);
    procedure PumpTabs();
  protected
    procedure DoResize(ANewWidth, ANewHeight: Int32); override;
    function  DoClose(): Boolean; override;
  published
    procedure tabHostTabChange(Sender: TObject; ANewIndex, AOldIndex: Int32);
    procedure MenuNewTab(Sender: TObject);
    procedure MenuNewWindow(Sender: TObject);
    procedure MenuCloseTab(Sender: TObject);
    procedure MenuQuit(Sender: TObject);
    procedure MenuCopy(Sender: TObject);
    procedure MenuPaste(Sender: TObject);
    procedure MenuSelectAll(Sender: TObject);
    procedure MenuZoomIn(Sender: TObject);
    procedure MenuZoomOut(Sender: TObject);
    procedure MenuZoomReset(Sender: TObject);
    procedure MenuToggleDarkMode(Sender: TObject);
    procedure MenuScrollUp(Sender: TObject);
    procedure MenuScrollDown(Sender: TObject);
    procedure MenuScrollEnd(Sender: TObject);
    procedure MenuAbout(Sender: TObject);
  public
    constructor Create(ADebugMode: Boolean = False); reintroduce;
    procedure AfterConstruction(); override;
    destructor Destroy(); override;

    procedure PumpTicks();
    function  AddTerminalTab(): TConsoleTab;
    function  ActiveTab(): TConsoleTab;
    function  ActiveTerminal(): TConsoleTerminalView;
    procedure ReconcileTabs();
    property Notebook: TFtNotebook read FTabHost;
    property DebugMode: Boolean read FDebugMode;
  end;

// Spawn another consolesama process (used by File ▸ New Window).
procedure SpawnNewConsolesama();

implementation

uses
  Math;

const
  O_WRONLY = 1;

function c_fork(): cint; cdecl; external 'c' name 'fork';
function c_setsid(): cint; cdecl; external 'c' name 'setsid';
function c_open(path: PChar; flags: cint): cint; cdecl; external 'c' name 'open';
function c_dup2(oldfd, newfd: cint): cint; cdecl; external 'c' name 'dup2';
function c_close(fd: cint): cint; cdecl; external 'c' name 'close';
function c_execv(path: PChar; argv: PPChar): cint; cdecl; external 'c' name 'execv';
procedure c_exit(status: cint); cdecl; external 'c' name '_exit';

var
  GDebugMode: Boolean = False;

// ----------------------------- Tick plumbing -----------------------------

procedure TConsoleSamaWindow.HandleTick(Sender: TObject);
begin
  PumpTicks();
end;

procedure SpawnNewConsolesama();
var
  pid, devNull, fd: cint;
  exe: string;
  argv: array[0..2] of PChar;
begin
  exe := ParamStr(0);
  if exe = '' then Exit;
  pid := c_fork();
  if pid = 0 then
  begin
    c_setsid();
    devNull := c_open(PChar('/dev/null'), O_WRONLY);
    if devNull >= 0 then
    begin
      c_dup2(devNull, 0);
      c_dup2(devNull, 1);
      c_dup2(devNull, 2);
    end;
    for fd := 3 to 255 do
      c_close(fd);
    argv[0] := PChar(exe);
    if GDebugMode then
    begin
      argv[1] := PChar('--debug');
      argv[2] := nil;
    end
    else
      argv[1] := nil;
    c_execv(PChar(exe), @argv[0]);
    c_exit(127);
  end;
end;

// ------------------------------- Window ----------------------------------

constructor TConsoleSamaWindow.Create(ADebugMode: Boolean);
begin
  inherited Create(980, 660, 'consolesama');
  FDebugMode := ADebugMode;
  FTabs := TList<TConsoleTab>.Create();
  FActiveIndex := -1;
  FTabCounter := 0;
  FLastPump := 0;
  FLastStatus := 0;
  FClosing := False;
  FCleanedUp := False;
  FInPump := False;
  FPendingCloses := TList<TConsoleTerminalView>.Create();
  FLastDarkMode := FtApp().DarkMode;
  GDebugMode := ADebugMode;
end;

procedure TConsoleSamaWindow.AfterConstruction();
begin
  inherited AfterConstruction();
  SetupUI();
  DoResize(Width, Height);

  // First terminal tab.
  AddTerminalTab();

  FtApp().SetTickCallback(@HandleTick);
end;

procedure TConsoleSamaWindow.Cleanup();
var
  i: Int32;
  tab: TConsoleTab;
begin
  if FCleanedUp then Exit;
  FCleanedUp := True;
  if Application <> nil then
    Application.ClearTickCallback();
  if FTabHost <> nil then
    FTabHost.OnTabChange := nil;
  if FPendingCloses <> nil then
  begin
    FPendingCloses.Clear();
    FPendingCloses := nil;
  end;
  if FTabs <> nil then
  begin
    for i := 0 to FTabs.Count - 1 do
    begin
      tab := FTabs[i];
      if tab <> nil then
      begin
        if tab.ScrollBar <> nil then
        begin
          tab.ScrollBar.OnScroll := nil;
          tab.ScrollBar := nil;
        end;
        if tab.View <> nil then
        begin
          tab.View.OnShortcut := nil;
          tab.View.OnTitle := nil;
          tab.View.OnExit := nil;
          if tab.View.PTY <> nil then
            tab.View.PTY.Terminate();
          tab.View := nil;
        end;
        tab.Page := nil;
      end;
    end;
    FTabs.Clear();
    FTabs := nil;
  end;
end;

function TConsoleSamaWindow.DoClose(): Boolean;
begin
  FClosing := True;
  Cleanup();
  Result := inherited DoClose();
end;

destructor TConsoleSamaWindow.Destroy();
begin
  Cleanup();
  inherited Destroy();
end;

procedure TConsoleSamaWindow.SetupUI();
begin
  // The status bar is a developer aid: shown only when --debug was passed.
  if statusBar <> nil then
    statusBar.Visible := FDebugMode;

  if tabHost = nil then
  begin
    WriteLn(StdErr, '[consolesama] FTML design has no Notebook with id tabHost.');
    Halt(2);
  end;

  if GetEnvironmentVariable('CS_DEBUG') = '1' then
    DumpLayout('after SetupUI');
end;

procedure TConsoleSamaWindow.DumpLayout(const ATag: string);
const
  ids: array[0..3] of string = ('menuBar', 'tabHost', 'statusBar', 'statusText');
var
  i: Int32;
  w: TFtWidget;
begin
  WriteLn(StdErr, '--- layout ', ATag, ' window=', Width, 'x', Height);
  for i := Low(ids) to High(ids) do
  begin
    w := FindWidget(ids[i]);
    if w = nil then
      WriteLn(StdErr, '  ', ids[i], ': <none>')
    else
      WriteLn(StdErr, '  ', ids[i], ': ', w.GetElementType(), ' x=', w.X, ' y=', w.Y,
        ' w=', w.Width, ' h=', w.Height, ' vis=', w.Visible);
  end;
  if FTabHost <> nil then
    WriteLn(StdErr, '  notebook pages=', FTabHost.PageCount,
      ' tabHeight=', FTabHost.TabHeight);
end;

function TConsoleSamaWindow.ActiveTab(): TConsoleTab;
begin
  if (FActiveIndex >= 0) and (FActiveIndex < FTabs.Count) then
    Result := TConsoleTab(FTabs[FActiveIndex])
  else
    Result := nil;
end;

function TConsoleSamaWindow.ActiveTerminal(): TConsoleTerminalView;
var
  tab: TConsoleTab;
begin
  tab := ActiveTab();
  if tab <> nil then
    Result := tab.View
  else
    Result := nil;
end;

function TConsoleSamaWindow.AddTerminalTab(): TConsoleTab;
const
  ScrollBarWidth = DefaultScrollBarWidth;
var
  page: TFtTabPage;
  pageWidget: TFtWidget;
  view: TConsoleTerminalView;
  sb: TFtScrollBar;
  tab: TConsoleTab;
  availW, availH, termW, headerH, pageX, pageY: Int32;
begin
  ReconcileTabs();
  Inc(FTabCounter);

  page := FTabHost.AddTab(Format('Terminal %d', [FTabCounter]), True);
  pageWidget := page;

  headerH := Round(FTabHost.EffectiveTabHeight());
  availW := FTabHost.Width;
  if headerH > 0 then
    availH := FTabHost.Height - headerH - 2
  else
    availH := FTabHost.Height;
  if availW < 100 then availW := 980;
  if availH < 100 then availH := 580;

  pageX := FTabHost.X;
  pageY := FTabHost.Y + headerH;
  termW := availW - ScrollBarWidth;
  if termW < 50 then termW := availW;

  pageWidget.SetBounds(pageX, pageY, availW, availH);

  view := TConsoleTerminalView.Create(pageWidget, pageX, pageY, termW, availH);
  view.OnShortcut := @HandleShortcut;
  view.OnTitle := @HandleTerminalTitle;
  view.OnExit := @HandleTerminalExit;

  sb := TFtScrollBar.CreateBoundsWithOrientation(pageWidget, pageX + termW, pageY, ScrollBarWidth, availH, ftoVertical);
  sb.CornerRadius := 3.0;
  view.ScrollBar := sb;

  tab := TConsoleTab.Create();
  tab.Page := pageWidget;
  tab.View := view;
  tab.ScrollBar := sb;
  tab.Title := Format('Terminal %d', [FTabCounter]);
  tab.CustomTitle := False;
  FTabs.Add(tab);

  FActiveIndex := FTabs.Count - 1;
  FTabHost.ActiveIndex := FActiveIndex;

  view.StartShell('', '');
  LayoutTabs();
  view.SetFocus();
  UpdateStatus();
  Result := tab;
end;

function TConsoleSamaWindow.IndexOfTerminal(ATerminal: TConsoleTerminalView): Int32;
var
  i: Int32;
begin
  Result := -1;
  if (ATerminal = nil) or (FTabs = nil) then Exit;
  for i := 0 to FTabs.Count - 1 do
    if TConsoleTab(FTabs[i]).View = ATerminal then
      Exit(i);
end;

// A terminal can report its shell exiting from inside its own Pump() call.
// Freeing the view there would pull the object out from under the running
// method, so the close is queued and executed once the pump loop is done.
procedure TConsoleSamaWindow.FlushPendingCloses();
var
  view: TConsoleTerminalView;
  idx: Int32;
begin
  if FPendingCloses = nil then Exit;
  while FPendingCloses.Count > 0 do
  begin
    view := TConsoleTerminalView(FPendingCloses[0]);
    FPendingCloses.Delete(0);
    idx := IndexOfTerminal(view);
    if idx >= 0 then
      CloseTab(idx);
  end;
end;

// The notebook's own tab close button destroys the page (and the terminal
// inside it) without telling the application. Drop any tab whose native page
// is gone so later layout/pump passes never touch freed widgets.
procedure TConsoleSamaWindow.ReconcileTabs();
var
  i, j: Int32;
  tab: TConsoleTab;
  alive, changed, needLayout: Boolean;
begin
  if FReconciling or (FTabHost = nil) or (FTabs = nil) then Exit;
  FReconciling := True;
  needLayout := False;
  try
    changed := False;
    i := 0;
    while i < FTabs.Count do
    begin
      tab := TConsoleTab(FTabs[i]);
      alive := False;
      if tab.Page <> nil then
      begin
        for j := 0 to FTabHost.PageCount - 1 do
          if FTabHost.GetPage(j) = tab.Page then
          begin
            alive := True;
            Break;
          end;
      end;
      if not alive then
      begin
        tab.ScrollBar := nil;
        tab.View := nil;
        tab.Page := nil;
        FTabs.Delete(i);
        changed := True;
      end
      else
        Inc(i);
    end;

    if not changed then Exit;

    if FTabs.Count = 0 then
    begin
      if not FClosing then
      begin
        FClosing := True;
        Close();
      end;
      Exit;
    end;
    FActiveIndex := FTabHost.ActiveIndex;
    if (FActiveIndex < 0) or (FActiveIndex >= FTabs.Count) then
      FActiveIndex := FTabs.Count - 1;
    FTabHost.ActiveIndex := FActiveIndex;
    needLayout := True;
    FocusActive();
    UpdateStatus();
  finally
    FReconciling := False;
  end;
  if needLayout then
    LayoutTabs();
end;

procedure TConsoleSamaWindow.CloseTab(AIndex: Int32);
var
  tab: TConsoleTab;
begin
  ReconcileTabs();
  if (AIndex < 0) or (AIndex >= FTabs.Count) then Exit;
  tab := TConsoleTab(FTabs[AIndex]);

  if tab.ScrollBar <> nil then
  begin
    tab.ScrollBar.Visible := False;
    tab.ScrollBar.OnScroll := nil;
    tab.ScrollBar := nil;
  end;
  if tab.View <> nil then
  begin
    tab.View.Visible := False;
    tab.View.OnShortcut := nil;
    tab.View.OnTitle := nil;
    tab.View.OnExit := nil;
    if tab.View.PTY <> nil then
      tab.View.PTY.Terminate();
    tab.View := nil;
  end;
  tab.Page := nil;

  FTabs.Delete(AIndex);

  if FTabHost <> nil then
    FTabHost.RemoveTab(AIndex, True);

  if FTabs.Count = 0 then
  begin
    Close();
    Exit;
  end;

  if AIndex >= FTabs.Count then
    FActiveIndex := FTabs.Count - 1
  else
    FActiveIndex := AIndex;
  FTabHost.ActiveIndex := FActiveIndex;
  LayoutTabs();
  FocusActive();
  UpdateStatus();
end;

procedure TConsoleSamaWindow.LayoutTabs();
const
  ScrollBarWidth = DefaultScrollBarWidth;
var
  i, availW, availH, termW, headerH, pageX, pageY: Int32;
  tab: TConsoleTab;
begin
  if FTabHost = nil then Exit;
  ReconcileTabs();

  // The notebook adapts its bottom edge based on status bar visibility.
  if (FStatusBar <> nil) and FStatusBar.Visible then
    FTabHost.SetBounds(FTabHost.X, FTabHost.Y, FTabHost.Width,
      FStatusBar.Y - FTabHost.Y)
  else
    FTabHost.SetBounds(FTabHost.X, FTabHost.Y, FTabHost.Width,
      Height - FTabHost.Y);

  headerH := Round(FTabHost.EffectiveTabHeight());
  availW := FTabHost.Width;
  if headerH > 0 then
    availH := FTabHost.Height - headerH - 2
  else
    availH := FTabHost.Height;
  if availW < 100 then availW := 980;
  if availH < 100 then availH := 580;

  pageX := FTabHost.X;
  pageY := FTabHost.Y + headerH;
  termW := availW - ScrollBarWidth;
  if termW < 50 then termW := availW;

  for i := 0 to FTabs.Count - 1 do
  begin
    tab := TConsoleTab(FTabs[i]);
    if tab.Page <> nil then
      tab.Page.SetBounds(pageX, pageY, availW, availH);

    if tab.View <> nil then
    begin
      tab.View.SetBounds(pageX, pageY, termW, availH);
      tab.View.Invalidate();
    end;

    if tab.ScrollBar <> nil then
    begin
      tab.ScrollBar.SetBounds(pageX + termW, pageY, ScrollBarWidth, availH);
      if tab.View <> nil then
        tab.View.UpdateScrollBar();
      tab.ScrollBar.Invalidate();
    end;
  end;
end;

procedure TConsoleSamaWindow.DoResize(ANewWidth, ANewHeight: Int32);
begin
  inherited DoResize(ANewWidth, ANewHeight);
  LayoutTabs();
end;

procedure TConsoleSamaWindow.FocusActive();
var
  tab: TConsoleTab;
begin
  tab := ActiveTab();
  if (tab <> nil) and (tab.View <> nil) then
    tab.View.SetFocus();
end;

procedure TConsoleSamaWindow.tabHostTabChange(Sender: TObject;
  ANewIndex, AOldIndex: Int32);
begin
  ReconcileTabs();
  if (ANewIndex >= 0) and (ANewIndex < FTabs.Count) then
  begin
    FActiveIndex := ANewIndex;
    LayoutTabs();
    FocusActive();
    UpdateStatus();
  end;
end;

procedure TConsoleSamaWindow.PumpTabs();
var
  i: Int32;
  tab: TConsoleTab;
begin
  if FTabs = nil then Exit;
  ReconcileTabs();
  FInPump := True;
  try
    for i := 0 to FTabs.Count - 1 do
    begin
      if i >= FTabs.Count then Break;
      tab := TConsoleTab(FTabs[i]);
      if tab.View <> nil then
        tab.View.Pump();
    end;
  finally
    FInPump := False;
  end;
  FlushPendingCloses();
end;

procedure TConsoleSamaWindow.PumpTicks();
var
  nowTick: UInt64;
  i: Int32;
  tab: TConsoleTab;
begin
  if FtApp().DarkMode <> FLastDarkMode then
  begin
    FLastDarkMode := FtApp().DarkMode;
    if FTabs <> nil then
    begin
      for i := 0 to FTabs.Count - 1 do
      begin
        tab := TConsoleTab(FTabs[i]);
        if tab.View <> nil then
          tab.View.RefreshThemeColors();
        if tab.ScrollBar <> nil then
          tab.ScrollBar.Invalidate();
      end;
    end;
    Invalidate();
  end;

  nowTick := GetTickCount64();
  if nowTick - FLastPump < 8 then
  begin
    Sleep(8 - Byte(nowTick - FLastPump));
    Exit;
  end;
  FLastPump := nowTick;

  PumpTabs();
  LayoutTabs();

  if nowTick - FLastStatus > 500 then
  begin
    FLastStatus := nowTick;
    UpdateStatus();
  end;
end;

procedure TConsoleSamaWindow.UpdateStatus();
var
  tab: TConsoleTab;
  right: string;
begin
  tab := ActiveTab();
  if FStatusText <> nil then
  begin
    if tab = nil then
      FStatusText.Text := 'Console'
    else
      FStatusText.Text := Format('%s — %dx%d', [tab.Title, tab.View.TermCols, tab.View.TermRows]);
  end;
  if FStatusRight <> nil then
  begin
    if (tab <> nil) and (tab.View.PTY <> nil) then
      right := Format('pid %d', [tab.View.PTY.ChildPid])
    else
      right := '';
    FStatusRight.Text := right;
  end;
end;

procedure TConsoleSamaWindow.UpdateTitle();
var
  tab: TConsoleTab;
begin
  tab := ActiveTab();
  if (tab <> nil) and tab.CustomTitle then
    Title := tab.Title + ' — Samarinda Console'
  else
    Title := 'Samarinda Console';
end;

procedure TConsoleSamaWindow.HandleTerminalTitle(Sender: TObject; const ATitle: string);
var
  i: Int32;
  tab: TConsoleTab;
begin
  for i := 0 to FTabs.Count - 1 do
  begin
    tab := TConsoleTab(FTabs[i]);
    if tab.View = Sender then
    begin
      if ATitle <> '' then
      begin
        tab.Title := ATitle;
        tab.CustomTitle := True;
      end
      else
      begin
        tab.Title := Format('Terminal %d', [i + 1]);
        tab.CustomTitle := False;
      end;
      FTabHost.GetPage(i).Title := tab.Title;
      if i = FActiveIndex then
      begin
        UpdateTitle();
        UpdateStatus();
      end;
      Break;
    end;
  end;
end;

procedure TConsoleSamaWindow.HandleTerminalExit(Sender: TObject);
var
  i: Int32;
  tab: TConsoleTab;
begin
  if FClosing then Exit;

  // Defer while a Pump() is on the stack: the sender is the view being pumped.
  if FInPump then
  begin
    if (Sender is TConsoleTerminalView) and
       (FPendingCloses.IndexOf(TConsoleTerminalView(Sender)) < 0) then
      FPendingCloses.Add(TConsoleTerminalView(Sender));
    Exit;
  end;

  for i := 0 to FTabs.Count - 1 do
  begin
    tab := TConsoleTab(FTabs[i]);
    if tab.View = Sender then
    begin
      CloseTab(i);
      Break;
    end;
  end;
end;

function TConsoleSamaWindow.HandleShortcut(Sender: TObject; AKeySym,
  AState: UInt32): Boolean;
var
  ctrl, shift: Boolean;
  ch: Byte;
  tab: TConsoleTab;
begin
  Result := False;
  ctrl := IsCtrlPressed(AState);
  shift := IsShiftPressed(AState);
  if not ctrl then Exit;

  ch := 0;
  if (AKeySym >= 32) and (AKeySym <= 126) then
  begin
    if (AKeySym >= Ord('a')) and (AKeySym <= Ord('z')) then
      ch := Byte(AKeySym - 32)
    else
      ch := Byte(AKeySym);
  end;

  if shift then
  begin
    case ch of
      Ord('T'):
        begin
          AddTerminalTab();
          Result := True;
        end;
      Ord('W'):
        begin
          CloseTab(FActiveIndex);
          Result := True;
        end;
      Ord('N'):
        begin
          SpawnNewConsolesama();
          Result := True;
        end;
      Ord('C'):
        begin
          tab := ActiveTab();
          if tab <> nil then tab.View.CopySelection();
          Result := True;
        end;
      Ord('V'):
        begin
          tab := ActiveTab();
          if tab <> nil then tab.View.PasteFromClipboard();
          Result := True;
        end;
      Ord('A'):
        begin
          tab := ActiveTab();
          if tab <> nil then tab.View.SelectAll();
          Result := True;
        end;
      Ord('D'):
        begin
          MenuToggleDarkMode(Self);
          Result := True;
        end;
    end;
    Exit;
  end;

  if (AKeySym = Ord('+')) or (AKeySym = Ord('=')) or (AKeySym = XK_KP_Add) then
  begin
    tab := ActiveTab();
    if tab <> nil then tab.View.Zoom(1);
    Result := True;
  end
  else if (AKeySym = Ord('-')) or (AKeySym = Ord('_')) or (AKeySym = XK_KP_Subtract) then
  begin
    tab := ActiveTab();
    if tab <> nil then tab.View.Zoom(-1);
    Result := True;
  end
  else if (AKeySym = Ord('0')) or (AKeySym = XK_KP_0) then
  begin
    tab := ActiveTab();
    if tab <> nil then tab.View.ResetZoom();
    Result := True;
  end
  else if ch = Ord('Q') then
  begin
    Close();
    Result := True;
  end;
end;

// --------------------------------- Menus ---------------------------------

procedure TConsoleSamaWindow.MenuNewTab(Sender: TObject);
begin
  AddTerminalTab();
end;

procedure TConsoleSamaWindow.MenuNewWindow(Sender: TObject);
begin
  SpawnNewConsolesama();
end;

procedure TConsoleSamaWindow.MenuCloseTab(Sender: TObject);
begin
  CloseTab(FActiveIndex);
end;

procedure TConsoleSamaWindow.MenuQuit(Sender: TObject);
begin
  Close();
end;

procedure TConsoleSamaWindow.MenuCopy(Sender: TObject);
var
  tab: TConsoleTab;
begin
  tab := ActiveTab();
  if tab <> nil then tab.View.CopySelection();
end;

procedure TConsoleSamaWindow.MenuPaste(Sender: TObject);
var
  tab: TConsoleTab;
begin
  tab := ActiveTab();
  if tab <> nil then tab.View.PasteFromClipboard();
end;

procedure TConsoleSamaWindow.MenuSelectAll(Sender: TObject);
var
  tab: TConsoleTab;
begin
  tab := ActiveTab();
  if tab <> nil then tab.View.SelectAll();
end;

procedure TConsoleSamaWindow.MenuZoomIn(Sender: TObject);
var
  tab: TConsoleTab;
begin
  tab := ActiveTab();
  if tab <> nil then tab.View.Zoom(1);
end;

procedure TConsoleSamaWindow.MenuZoomOut(Sender: TObject);
var
  tab: TConsoleTab;
begin
  tab := ActiveTab();
  if tab <> nil then tab.View.Zoom(-1);
end;

procedure TConsoleSamaWindow.MenuZoomReset(Sender: TObject);
var
  tab: TConsoleTab;
begin
  tab := ActiveTab();
  if tab <> nil then tab.View.ResetZoom();
end;

procedure TConsoleSamaWindow.MenuToggleDarkMode(Sender: TObject);
var
  i: Int32;
  tab: TConsoleTab;
begin
  FtApp().DarkMode := not FtApp().DarkMode;
  FLastDarkMode := FtApp().DarkMode;
  if FTabs <> nil then
  begin
    for i := 0 to FTabs.Count - 1 do
    begin
      tab := TConsoleTab(FTabs[i]);
      if tab.View <> nil then
        tab.View.RefreshThemeColors();
      if tab.ScrollBar <> nil then
        tab.ScrollBar.Invalidate();
    end;
  end;
  Invalidate();
end;

procedure TConsoleSamaWindow.MenuScrollUp(Sender: TObject);
var
  tab: TConsoleTab;
begin
  tab := ActiveTab();
  if tab <> nil then tab.View.ScrollPage(1);
end;

procedure TConsoleSamaWindow.MenuScrollDown(Sender: TObject);
var
  tab: TConsoleTab;
begin
  tab := ActiveTab();
  if tab <> nil then tab.View.ScrollPage(-1);
end;

procedure TConsoleSamaWindow.MenuScrollEnd(Sender: TObject);
var
  tab: TConsoleTab;
begin
  tab := ActiveTab();
  if tab <> nil then tab.View.ScrollToEnd();
end;

procedure TConsoleSamaWindow.MenuAbout(Sender: TObject);
begin
  FtShowInfo('About Samarinda Console',
    'A terminal built with Floria Toolkit',
    'Samarinda Console is a terminal console built on Floria Toolkit, ' +
    'with its window UI modelled in FTML and embedded into the executable.' + LineEnding +
    'Copyright (c) 2026 Dio Affriza');
end;

end.
