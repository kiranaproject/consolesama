// consolesama.window.test.pas — integration tests for application window and FTML
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit ConsoleSama.Window.Test;

interface

uses
  Classes, SysUtils, Math, blaise.testing,
  Floria.Toolkit,
  ConsoleSama.Terminal,
  ConsoleSama.Window;

type
  TConsoleWindowTest = class(TTestCase)
  private
    FWindow: TConsoleSamaWindow;
  protected
    procedure SetUp(); override;
    procedure TearDown(); override;
  published
    procedure TestWindowCreation();
    procedure TestTabManagement();
    procedure TestMainMenuPositionOnResize();
    procedure TestTerminalSelectionLifecycle();
    procedure TestTerminalFontConfiguration();
    procedure TestStatusBarInitialPosition();
    procedure TestThemeColorAdaptation();
    procedure TestContainerAndPanelSeparation();
    procedure TestTerminalWidthFollowsWindowResize();
    procedure TestTerminalScrollBarLifecycle();
    procedure TestWindowResizePreservesOutputAndReflow();
    procedure TestOddEvenColumnWidthReflowNoCursorShift();
    procedure TestNotebookCloseButtonThenNewTab();
  end;

implementation

function RepeatChar(const ACh: string; ACount: Int32): string;
var
  k: Int32;
begin
  Result := '';
  for k := 1 to ACount do
    Result := Result + ACh;
end;

procedure TConsoleWindowTest.SetUp();
begin
  try
    FtApp().Initialize();
  except
    on E: Exception do
      Fail('FtApp.Initialize failed: ' + E.Message);
  end;

  FWindow := TConsoleSamaWindow.Create();
end;

procedure TConsoleWindowTest.TearDown();
begin
  if FWindow <> nil then
  begin
    FWindow.Close();
    FWindow := nil;
  end;
end;

procedure TConsoleWindowTest.TestWindowCreation();
var
  menuW, rightLbl: TFtWidget;
begin
  AssertNotNull('Window should be created', FWindow);
  AssertNotNull('Notebook should be found from FTML', FWindow.Notebook);
  AssertTrue('Window should have at least 1 tab', FWindow.Notebook.PageCount >= 1);

  menuW := FWindow.FindWidget('menuBar');
  AssertNotNull('ConsoleMenuBar component should resolve', menuW);
  AssertEquals('Menu bar height from ConsoleMetrics.mjs', 28, menuW.Height);
  AssertNotNull('File menu item newTabItem resolved', FWindow.FindMenuItem('newTabItem'));
  AssertNotNull('Edit menu item copyItem resolved', FWindow.FindMenuItem('copyItem'));
  AssertNotNull('View menu item darkModeItem resolved', FWindow.FindMenuItem('darkModeItem'));
  AssertNotNull('Help menu item aboutItem resolved', FWindow.FindMenuItem('aboutItem'));

  rightLbl := FWindow.FindWidget('statusRight');
  AssertNotNull('ConsoleStatusBar right label resolved', rightLbl);
  AssertEquals('Status right width from ConsoleMetrics.mjs', 260, rightLbl.Width);
end;

procedure TConsoleWindowTest.TestTabManagement();
var
  singleY, singleH, multiY, multiH: Int32;
begin
  AssertEquals('Initial tab count', 1, FWindow.Notebook.PageCount);
  AssertEquals('Notebook MaxTabWidth is 220.0', 220.0, FWindow.Notebook.MaxTabWidth, 0.001);
  AssertTrue('Notebook AutoHideSingleTab is enabled', FWindow.Notebook.AutoHideSingleTab);
  AssertFalse('Tab header hidden when only 1 tab is open', FWindow.Notebook.IsTabBarVisible());
  AssertEquals('EffectiveTabHeight is 0 with 1 tab', 0.0, FWindow.Notebook.EffectiveTabHeight(), 0.001);

  singleY := FWindow.ActiveTerminal().Y;
  singleH := FWindow.ActiveTerminal().Height;
  AssertEquals('Single-tab terminal starts at notebook top', FWindow.Notebook.Y, singleY);

  // Adding a second tab reveals the tab header and shifts the terminal down
  FWindow.AddTerminalTab();
  AssertEquals('Tab count is 2 after AddTerminalTab', 2, FWindow.Notebook.PageCount);
  AssertTrue('Tab header visible when 2 tabs are open', FWindow.Notebook.IsTabBarVisible());
  AssertTrue('EffectiveTabHeight > 0 with 2 tabs', FWindow.Notebook.EffectiveTabHeight() > 0.0);
  multiY := FWindow.ActiveTerminal().Y;
  multiH := FWindow.ActiveTerminal().Height;
  AssertTrue('Two-tab terminal Y shifts down for tab header', multiY > singleY);
  AssertTrue('Two-tab terminal height shrinks for tab header', multiH < singleH);

  // Closing back down to 1 tab hides the tab header again and reclaims vertical space
  FWindow.Notebook.RemoveTab(1);
  FWindow.ReconcileTabs();
  AssertEquals('Tab count returns to 1', 1, FWindow.Notebook.PageCount);
  AssertFalse('Tab header hidden again with 1 tab', FWindow.Notebook.IsTabBarVisible());
  AssertEquals('Terminal Y returns to notebook top', FWindow.Notebook.Y, FWindow.ActiveTerminal().Y);
  AssertEquals('Terminal height reclaims header space', singleH, FWindow.ActiveTerminal().Height);
end;

procedure TConsoleWindowTest.TestTerminalFontConfiguration();
var
  term: TConsoleTerminalView;
  advI, advW, advM: Float64;
  initialSize: Int32;
begin
  term := FWindow.ActiveTerminal();
  AssertNotNull('Active terminal should exist', term);
  AssertTrue('Terminal font ref should be valid', term.FontRef.Valid);

  // Verify monospace font family contains 'Ubuntu Mono' or 'Mono'
  AssertTrue('Font family should be fixed-width mono: ' + term.FontFamily,
    (Pos('Mono', term.FontFamily) >= 0) or (Pos('mono', term.FontFamily) >= 0));

  // Verify fixed width: character advances for 'i', 'W', 'm' must be equal
  advI := term.FontRef.AsciiAdvance('i');
  advW := term.FontRef.AsciiAdvance('W');
  advM := term.FontRef.AsciiAdvance('m');

  AssertEquals('Monospace advance for i equals W', advI, advW, 0.001);
  AssertEquals('Monospace advance for m equals W', advM, advW, 0.001);
  AssertEquals('Cell width matches font advance', Ceil(advW), Round(term.CellWidth));

  // Test Zoom retention of font family
  initialSize := term.FontSize;
  term.Zoom(2);
  AssertEquals('Zoom in increments font size by 2', initialSize + 2, term.FontSize);
  AssertTrue('Font family preserved after zoom', (Pos('Mono', term.FontDesc) >= 0));

  term.ResetZoom();
  AssertEquals('ResetZoom restores base font size', term.BaseFontSize, term.FontSize);
  AssertEquals('Font size restored to initial', initialSize, term.FontSize);
end;

procedure TConsoleWindowTest.TestStatusBarInitialPosition();
var
  sb, st: TFtWidget;
begin
  sb := FWindow.FindWidget('statusBar');
  AssertNotNull('Status bar widget should exist', sb);
  st := FWindow.FindWidget('statusText');
  AssertNotNull('Status text widget should exist', st);
  AssertFalse('Status bar is hidden unless --debug is passed', sb.Visible);

  // Status bar should be docked to the bottom from the very start, without any manual window resize
  AssertEquals('Status bar X is 0', 0, sb.X);
  AssertEquals('Status bar width fills window width', FWindow.Width, sb.Width);
  AssertEquals('Status bar bottom edge touches window bottom', FWindow.Height, sb.Y + sb.Height);

  // Status text should be vertically positioned inside the status bar
  AssertTrue('Status text Y is inside status bar: st.Y=' + IntToStr(st.Y) + ', sb.Y=' + IntToStr(sb.Y),
    st.Y >= sb.Y);
  AssertTrue('Status text bottom is within status bar: st.bottom=' + IntToStr(st.Y + st.Height) + ', sb.bottom=' + IntToStr(sb.Y + sb.Height),
    (st.Y + st.Height) <= (sb.Y + sb.Height));

  // When status bar is hidden, notebook claims the space down to the window's bottom
  AssertEquals('Notebook claims space to bottom when status bar hidden',
    FWindow.Height - FWindow.Notebook.Y, FWindow.Notebook.Height);

  // When status bar becomes visible, notebook stops above the status bar
  sb.Visible := True;
  FWindow.SetBounds(0, 0, FWindow.Width, FWindow.Height);
  AssertTrue('Status bar is visible', sb.Visible);
  AssertEquals('Notebook stops above status bar when visible',
    sb.Y - FWindow.Notebook.Y, FWindow.Notebook.Height);

  // When status bar is hidden again, notebook re-expands
  sb.Visible := False;
  FWindow.SetBounds(0, 0, FWindow.Width, FWindow.Height);
  AssertFalse('Status bar is hidden again', sb.Visible);
  AssertEquals('Notebook re-claims space to bottom',
    FWindow.Height - FWindow.Notebook.Y, FWindow.Notebook.Height);
end;

procedure TConsoleWindowTest.TestMainMenuPositionOnResize();
var
  menuW: TFtWidget;
begin
  menuW := FWindow.FindWidget('menuBar');
  AssertNotNull('Menu bar widget should exist', menuW);
  AssertEquals('Menu bar initially pinned at X=0', 0, menuW.X);
  AssertEquals('Menu bar initially pinned at Y=0', 0, menuW.Y);

  // Resize window to different dimensions and offset coordinates
  FWindow.SetBounds(150, 120, 1024, 768);

  AssertEquals('Menu bar must stay at X=0 after window resize', 0, menuW.X);
  AssertEquals('Menu bar must stay at Y=0 after window resize', 0, menuW.Y);
end;

procedure TConsoleWindowTest.TestTerminalSelectionLifecycle();
var
  term: TConsoleTerminalView;
begin
  term := FWindow.ActiveTerminal();
  AssertNotNull('Active terminal should exist', term);

  // Initial state: no selection, not selecting
  AssertFalse('Initially not selecting', term.Selecting);
  AssertFalse('Initially no selection active', term.HasSelection);

  // 1. Single click (mouse down and release at same coordinate):
  // Must NOT activate selection and must NOT get stuck in selecting mode
  term.HandleMouseDown(nil, 60, 60, 1);
  AssertTrue('Selecting while button held down', term.Selecting);
  AssertFalse('No selection active before drag', term.HasSelection);

  term.HandleMouseUp(nil, 60, 60, 1);
  AssertFalse('Selecting false after release', term.Selecting);
  AssertFalse('No selection active after single click', term.HasSelection);

  // 2. Hovering mouse without button held:
  // Must NOT enter drag-select mode
  term.HandleMouseMove(nil, 240, 60);
  AssertFalse('Hover must not trigger selecting', term.Selecting);
  AssertFalse('Hover must not create selection', term.HasSelection);

  // 3. Drag select (mouse down, drag across columns, mouse up):
  term.HandleMouseDown(nil, 60, 60, 1);
  term.HandleMouseMove(nil, 240, 60);
  AssertTrue('Selecting is true while dragging', term.Selecting);
  AssertTrue('Selection is active while dragging', term.HasSelection);

  term.HandleMouseUp(nil, 240, 60, 1);
  AssertFalse('Selecting is false after mouse up', term.Selecting);
  AssertTrue('Selection remains active after drag release', term.HasSelection);

  // 4. Moving mouse after drag without button held:
  // Must NOT expand or alter the selection
  term.HandleMouseMove(nil, 400, 120);
  AssertFalse('Hover after drag must not be selecting', term.Selecting);
  AssertTrue('Selection stays active until cleared', term.HasSelection);

  // 5. Single click clears the previous selection:
  term.HandleMouseDown(nil, 300, 300, 1);
  AssertFalse('New click clears previous selection', term.HasSelection);
  term.HandleMouseUp(nil, 300, 300, 1);
  AssertFalse('After click release, no selection', term.HasSelection);
  AssertFalse('Not selecting', term.Selecting);
end;

procedure TConsoleWindowTest.TestThemeColorAdaptation();
var
  term: TConsoleTerminalView;
  origDark: Boolean;
begin
  term := FWindow.ActiveTerminal();
  AssertNotNull('Active terminal should exist', term);

  origDark := FtApp().DarkMode;
  try
    // 1. Light mode test via PumpTicks
    FtApp().DarkMode := False;
    FWindow.PumpTicks();
    AssertFalse('Terminal should be in light mode', term.IsDark);
    AssertEquals('Light mode background is white', $00FFFFFF, Int32(term.DefaultBackground.Value));
    AssertEquals('Light mode foreground is slate', $001E293B, Int32(term.DefaultForeground.Value));

    // 2. Dark mode test via PumpTicks
    FtApp().DarkMode := True;
    FWindow.PumpTicks();
    AssertTrue('Terminal should be in dark mode', term.IsDark);
    AssertEquals('Dark mode background is dark navy', $00171A21, Int32(term.DefaultBackground.Value));
    AssertEquals('Dark mode foreground is light slate', $00D8DEE9, Int32(term.DefaultForeground.Value));

    // 3. Dynamic sync during HandlePaint
    FtApp().DarkMode := False;
    term.HandlePaint(nil, nil);
    AssertFalse('Terminal should dynamically sync to light mode during paint', term.IsDark);
    AssertEquals('Light mode background restored', $00FFFFFF, Int32(term.DefaultBackground.Value));
  finally
    FtApp().DarkMode := origDark;
    FWindow.PumpTicks();
  end;
end;

procedure TConsoleWindowTest.TestContainerAndPanelSeparation();
var
  rootW, statusW: TFtWidget;
begin
  rootW := FWindow.FindWidget('root');
  AssertNotNull('Root container should exist', rootW);
  AssertTrue('Root is TFtContainer', rootW is TFtContainer);
  AssertFalse('Root is NOT TFtPanel', rootW is TFtPanel);

  statusW := FWindow.FindWidget('statusBar');
  AssertNotNull('Status bar widget should exist', statusW);
  AssertTrue('Status bar is TFtPanel', statusW is TFtPanel);
end;

procedure TConsoleWindowTest.TestTerminalWidthFollowsWindowResize();
var
  tab: TConsoleTab;
  initialW, initialCols: Int32;
begin
  tab := FWindow.ActiveTab();
  AssertNotNull('Active tab should exist', tab);
  AssertNotNull('Terminal view should exist', tab.View);

  initialW := tab.View.Width;
  initialCols := tab.View.TermCols;
  AssertTrue('Initial width > 800: ' + IntToStr(initialW), initialW >= 800);
  AssertTrue('Initial cols > 60: ' + IntToStr(initialCols), initialCols >= 60);

  // 1. Expand window width to 1400
  FWindow.SetBounds(0, 0, 1400, 700);

  AssertTrue('Terminal width expanded: ' + IntToStr(tab.View.Width),
    tab.View.Width > initialW + 300);
  AssertTrue('Terminal columns increased: ' + IntToStr(tab.View.TermCols),
    tab.View.TermCols > initialCols + 20);

  // 2. Shrink window width to 800
  FWindow.SetBounds(0, 0, 800, 600);

  AssertTrue('Terminal width shrunk: ' + IntToStr(tab.View.Width),
    tab.View.Width < initialW);
  AssertTrue('Terminal columns decreased: ' + IntToStr(tab.View.TermCols),
    tab.View.TermCols < initialCols);
end;

procedure TConsoleWindowTest.TestTerminalScrollBarLifecycle();
var
  tab: TConsoleTab;
  sb: TFtScrollBar;
  i: Int32;
begin
  tab := FWindow.ActiveTab();
  AssertNotNull('Active tab should exist', tab);
  AssertNotNull('Terminal view should exist', tab.View);
  sb := tab.ScrollBar;
  AssertNotNull('Scroll bar should exist', sb);
  AssertEquals('Scroll bar must be vertical', Ord(ftoVertical), Ord(sb.Orientation));

  // Scrollbar must be pinned to the right edge of the terminal view
  AssertEquals('ScrollBar X is next to View X+W', tab.View.X + tab.View.Width, sb.X);
  AssertEquals('ScrollBar height matches View height', tab.View.Height, sb.Height);
  AssertEquals('ScrollBar width matches DefaultScrollBarWidth', DefaultScrollBarWidth, sb.Width);

  // Initially 0 history lines
  AssertEquals('Initially 0 history count', 0, tab.View.Screen.HistoryCount());
  AssertEquals('Scrollbar max is 0', 0.0, sb.Max, 0.001);

  // Feed 50 lines to generate scrollback history
  for i := 1 to 50 do
    tab.View.Screen.Feed('Line ' + IntToStr(i) + #13#10);

  tab.View.UpdateScrollBar();
  AssertTrue('History count should be > 0: ' + IntToStr(tab.View.Screen.HistoryCount()),
    tab.View.Screen.HistoryCount() > 0);
  AssertEquals('Scrollbar max matches history count', tab.View.Screen.HistoryCount(), Round(sb.Max));
  AssertEquals('Scrollbar value at bottom equals max', sb.Max, sb.Value, 0.001);

  // Test scrolling via scrollbar value
  sb.Value := 0.0; // scroll to top
  AssertTrue('Screen scroll offset changed after scrolling to top: ' + IntToStr(tab.View.Screen.ScrollOffset()),
    tab.View.Screen.ScrollOffset() > 0);

  // Scrolling to bottom
  tab.View.ScrollToEnd();
  AssertEquals('Scroll offset is 0 after ScrollToEnd', 0, tab.View.Screen.ScrollOffset());
  AssertEquals('Scrollbar value returned to max', sb.Max, sb.Value, 0.001);
end;

procedure TConsoleWindowTest.TestWindowResizePreservesOutputAndReflow();
var
  tab: TConsoleTab;
  initialCols, initialRows, i: Int32;
  lineText: string;
begin
  tab := FWindow.ActiveTab();
  AssertNotNull('Active tab should exist', tab);
  AssertNotNull('View should exist', tab.View);

  // Set window to standard size 1000x600
  FWindow.SetBounds(0, 0, 1000, 600);
  initialCols := tab.View.TermCols;
  initialRows := tab.View.TermRows;

  // Feed 20 lines of labeled output followed by a prompt
  for i := 1 to 20 do
  begin
    lineText := Format('Header-%.2d-Content: ', [i]) + RepeatChar(Chr(Ord('A') + (i mod 26)), 60);
    tab.View.Screen.Feed(lineText + #13#10);
  end;
  tab.View.Screen.Feed('user@samarinda:~$ ');

  // Verify prompt is on bottom row
  AssertTrue('Prompt visible on current screen', Pos('user@samarinda:~$', tab.View.Screen.ViewLineText(tab.View.Screen.CursorY)) >= 0);

  // Shrink window height and width significantly (down to 600x350)
  FWindow.SetBounds(0, 0, 600, 350);
  AssertTrue('Columns decreased after shrink', tab.View.TermCols < initialCols);
  AssertTrue('Rows decreased after shrink', tab.View.TermRows < initialRows);

  // Prompt must still be visible on screen at the bottom
  AssertTrue('Prompt still visible after shrink', Pos('user@samarinda:~$', tab.View.Screen.ViewLineText(tab.View.Screen.CursorY)) >= 0);

  // Expand window back up to large size (1200x800)
  FWindow.SetBounds(0, 0, 1200, 800);
  AssertTrue('Columns increased after expand', tab.View.TermCols > initialCols);
  AssertTrue('Rows increased after expand', tab.View.TermRows > initialRows);

  // Output at the top should have returned to the screen!
  // Header-01 was the first line fed; on a tall screen of 800px height (~45+ rows), Header-01..Header-20 and the prompt must all fit on screen!
  AssertTrue('First header line returned to screen on expand: ' + tab.View.Screen.ViewLineText(0),
    Pos('Header-01', tab.View.Screen.ViewLineText(0)) >= 0);
  AssertTrue('Prompt is still present on screen',
    Pos('user@samarinda:~$', tab.View.Screen.ViewLineText(tab.View.Screen.CursorY)) >= 0);
end;

procedure TConsoleWindowTest.TestOddEvenColumnWidthReflowNoCursorShift();
var
  tab: TConsoleTab;
  cellW, w74, w75: Int32;
begin
  tab := FWindow.ActiveTab();
  AssertNotNull('Active tab should exist', tab);
  cellW := Round(tab.View.CellWidth);

  // Compute exact window widths for 74 and 75 terminal columns:
  // termW = availW - DefaultScrollBarWidth; cols = Floor(termW / cellW)
  w74 := 74 * cellW + DefaultScrollBarWidth;
  w75 := 75 * cellW + DefaultScrollBarWidth;

  // Set to 75 columns first
  FWindow.SetBounds(0, 0, w75, 500);
  AssertEquals('TermCols at w75', 75, tab.View.TermCols);

  // Clear and feed a 74-character prompt line (e.g. 40 chars prompt + 34 chars command)
  tab.View.Screen.Feed(#27'[2J'#27'[H');
  tab.View.Screen.Feed('user@box:~/projects/kirana/consolesama$ ls -la /var/log/syslog 12345678901');
  AssertEquals('Prompt length on 75 cols is 74 chars', 74, tab.View.Screen.CursorX);
  AssertEquals('Cursor row is 0 on 75 cols', 0, tab.View.Screen.CursorY);

  // Resize window width down to 74 columns (even)
  FWindow.SetBounds(0, 0, w74, 500);
  AssertEquals('TermCols at w74', 74, tab.View.TermCols);
  // With a live shell the active line is left in place (truncated to the new
  // width) so the shell's SIGWINCH redraw starts from a consistent row. Until
  // that redraw arrives the cursor is clamped to the last column of the line.
  AssertEquals('Cursor row at 74 cols stays on row 0', 0, tab.View.Screen.CursorY);
  AssertEquals('Cursor col at 74 cols clamped to col 73', 73, tab.View.Screen.CursorX);

  // Resize window width back up to 75 columns (odd)
  FWindow.SetBounds(0, 0, w75, 500);
  AssertEquals('TermCols at w75 again', 75, tab.View.TermCols);
  AssertEquals('Cursor row restored to 0 at 75 cols', 0, tab.View.Screen.CursorY);
  AssertEquals('Cursor col at 75 cols', 73, tab.View.Screen.CursorX);

  // Resize down to 74 columns again: must not jump further left
  FWindow.SetBounds(0, 0, w74, 500);
  AssertEquals('TermCols at w74 second time', 74, tab.View.TermCols);
  AssertEquals('Cursor row at 74 cols second time', 0, tab.View.Screen.CursorY);
  AssertEquals('Cursor col at 74 cols second time', 73, tab.View.Screen.CursorX);
end;

// The notebook's own tab close button frees the page and the terminal inside
// it without notifying the application. Reopening a tab afterwards used to
// walk into that freed state and segfault.
procedure TConsoleWindowTest.TestNotebookCloseButtonThenNewTab();
var
  first, second: TConsoleTab;
begin
  AssertEquals('Starts with one tab', 1, FWindow.Notebook.PageCount);

  second := FWindow.AddTerminalTab();
  AssertNotNull('Second tab created', second);
  AssertEquals('Two tabs after adding', 2, FWindow.Notebook.PageCount);

  // This is exactly what the tab strip's close button does internally.
  FWindow.Notebook.RemoveTab(1);
  FWindow.ReconcileTabs();
  AssertEquals('Application tracks one tab after the page was freed',
    1, FWindow.Notebook.PageCount);

  // Reopening must not touch the freed page or terminal.
  FWindow.AddTerminalTab();
  AssertEquals('Tab reopened', 2, FWindow.Notebook.PageCount);

  // And the window keeps working: layout + pump pass over both tabs.
  FWindow.SetBounds(0, 0, 1000, 620);
  FWindow.PumpTicks();

  first := FWindow.ActiveTab();
  AssertNotNull('Active tab still valid', first);
  AssertNotNull('Active view still valid', first.View);
  AssertNotNull('Active page still valid', first.Page);
  AssertTrue('Active page is in notebook', first.Page.Parent = FWindow.Notebook);
end;

initialization
  RegisterTest(TConsoleWindowTest);

end.
