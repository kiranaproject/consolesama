// consolesama.vt.pas — VT100/xterm terminal emulator core
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit ConsoleSama.Vt;

interface

uses
  Classes, SysUtils;

const
  DefaultScrollbackLines = 5000;
  MaxCombiningMarks = 3;

type
  TTermColorKind = (tckDefault, tckIndexed, tckRGB);

  TTermColor = record
    Kind: TTermColorKind;
    Value: UInt32;   // palette index or $00RRGGBB
  end;

  TTermAttr = record
    FG: TTermColor;
    BG: TTermColor;
    Bold, Dim, Italic, Underline, Blink, Reverse, Hidden, Strike: Boolean;
  end;

  // Mouse reporting, as negotiated with the application via DECSET/DECRST.
  //   tmmX10         press only (mode 9)
  //   tmmNormal      press and release (mode 1000)
  //   tmmButtonEvent press, release and drag while a button is held (1002)
  //   tmmAnyEvent    every motion, button held or not (1003)
  TMouseMode = (tmmNone, tmmX10, tmmNormal, tmmButtonEvent, tmmAnyEvent);

  // Wire format for the reports.
  //   tmeX10    ESC [ M Cb Cx Cy, single bytes offset by 32
  //   tmeUtf8   same, but Cb/Cx/Cy encoded as UTF-8 (mode 1005)
  //   tmeSGR    ESC [ < Cb ; Cx ; Cy M (press) / m (release) (mode 1006)
  //   tmeUrxvt  ESC [ Cb ; Cx ; Cy M (mode 1015)
  TMouseEncoding = (tmeX10, tmeUtf8, tmeSGR, tmeUrxvt);

  TCellFlag = (cfWideLead, cfWideTail);

  // Combining marks are stored on the cell they decorate so they keep the
  // same width as their base character. Fixed-size arrays keep TTermCell a
  // plain-old-data record, which the buffer code relies on (it memmoves cells).
  TTermCell = record
    Code: UInt32;    // Unicode code point; 0 means blank
    Attr: TTermAttr;
    Flags: set of TCellFlag;
    Comb: array[0..MaxCombiningMarks - 1] of UInt32;
    CombCount: Byte;
  end;

  TTermLine = array of TTermCell;

  TVtParseState = (stGround, stEscape, stCsi, stOsc, stOscEsc, stString, stStringEsc);

  TTermBellEvent = procedure(Sender: TObject) of object;
  TTermTitleEvent = procedure(Sender: TObject; const ATitle: string) of object;
  TTermClipboardEvent = procedure(Sender: TObject; const AText: string) of object;

  // TTerminalEmulator
  TTerminalEmulator = class
  private
    FCols: Int32;
    FRows: Int32;
    FMaxScrollback: Int32;
    // Main screen: the last FRows entries are the visible viewport; entries
    // before them are scrollback.
    FLines: array of TTermLine;
    FLinesWrapped: array of Boolean;
    FSavedLines: array of TTermLine;
    FSavedLinesWrapped: array of Boolean;
    FAltScreen: Boolean;
    FAltCursorX, FAltCursorY: Int32;

    FCursorX, FCursorY: Int32;
    FSavedCursorX, FSavedCursorY: Int32;
    FSavedPen: TTermAttr;
    FViewOffset: Int32;
    FCursorVisible: Boolean;
    FPen: TTermAttr;

    FScrollTop, FScrollBottom: Int32;  // 0-based inclusive
    FOriginMode: Boolean;
    FAutoWrap: Boolean;
    FWrapPending: Boolean;
    FInsertMode: Boolean;
    FAppCursorKeys: Boolean;
    FAppKeypad: Boolean;
    FBracketedPaste: Boolean;
    FMouseMode: TMouseMode;
    FMouseEncoding: TMouseEncoding;
    FNewLineMode: Boolean;
    FReverseVideo: Boolean;
    FTabStops: array of Boolean;

    // Character set designation. TUI programs (notably the Free Pascal IDE)
    // switch to DEC Special Graphics to draw boxes and then emit the ASCII
    // range $60..$7E, which must be translated to line-drawing glyphs.
    FG0Special: Boolean;   // G0 designated as DEC Special Graphics
    FG1Special: Boolean;   // G1 designated as DEC Special Graphics
    FShiftOut: Boolean;    // SO active: G1 is in use instead of G0

    FState: TVtParseState;
    FParams: array[0..31] of Int32;
    FParamCount: Int32;
    FParamDigits: Boolean;
    FPrivate: Byte;      // Ord('?') Ord('>') Ord('<') Ord('=') or 0
    FIntermediates: string;
    FFinalByte: Byte;
    FOSCBuf: string;

    FUtf8Code: UInt32;
    FUtf8Need: Int32;
    FUtf8Have: Int32;

    FTitle: string;
    FResponse: string;
    FBell: Boolean;
    FChanged: Boolean;

    FOnBell: TTermBellEvent;
    FOnTitle: TTermTitleEvent;
    FOnClipboard: TTermClipboardEvent;

    procedure AllocScreen(ACols, ARows: Int32);
    function  NewLine(): TTermLine;
    function  VisibleTop(): Int32;
    procedure ClearLine(ALine: TTermLine; AX1, AX2: Int32);
    procedure ClearRow(AY, AX1, AX2: Int32);
    procedure ClearScreenLines(AX1, AX2: Int32);
    procedure ResetPen();
    procedure ResetTabStops();
    function  GetScreenRow(AY: Int32): Int32;  // cursor row -> FLines index
    function  CursorLine(): TTermLine;
    procedure PutChar(AChar: UInt32);
    procedure PutString(const AText: string);
    function  TranslateCharset(AChar: UInt32): UInt32;
    procedure AttachCombining(AChar: UInt32);
    procedure EraseCell(ACellIndex: Int32);
    procedure NewlineWithScroll();
    procedure ReverseIndex();
    procedure ScrollUpRegion(ACount: Int32);
    procedure ScrollDownRegion(ACount: Int32);
    procedure ScrollFullUp(ACount: Int32);
    procedure EnsureScrollable();
    procedure SetCursor(AX, AY: Int32);
    procedure SaveCursor();
    procedure RestoreCursor();
    procedure EnterAltScreen(AClear: Boolean);
    procedure LeaveAltScreen();
    procedure DoTab();
    procedure DoBackTab();
    procedure FeedByte(AByte: Byte);
    procedure HandleControl(AByte: Byte);
    procedure HandleEscape(AByte: Byte);
    procedure HandleCsiByte(AByte: Byte);
    procedure ExecuteCsi();
    procedure ExecuteSgr();
    procedure HandleOsc();
    procedure HandleOscDispatch();
    function  Param(AIndex, ADefault: Int32): Int32;
    procedure ApplySgrColor(AIsForeground: Boolean; ACodeIndex: Int32; out AUsed: Int32);
    procedure AddUtf8Byte(AByte: Byte);
    procedure Reset();
  public
    constructor Create(ACols, ARows: Int32; AMaxScrollback: Int32 = DefaultScrollbackLines);
    destructor Destroy(); override;

    procedure Feed(ABuffer: PByte; ACount: Int32); overload;
    procedure Feed(const AData: string); overload;
    procedure Resize(ACols, ARows: Int32; AReflowScreen: Boolean = True);
    procedure Clear();

    // View access (0-based; row 0 is the top visible row after scrolling).
    function  ViewCell(AViewRow, ACol: Int32): TTermCell;
    function  ViewLineText(AViewRow: Int32; ATrimRight: Boolean = True): string;
    function  CellText(const ACell: TTermCell): string;
    function  GetMouseTracking(): Boolean;

    // True for code points in the right-to-left scripts the renderer lays out
    // through the bidi pipeline (Hebrew, Arabic and their presentation forms).
    static function IsRtlCodePoint(ACode: UInt32): Boolean;
    function  SelectedText(ALine1, ACol1, ALine2, ACol2: Int32): string;

    function  HistoryCount(): Int32;
    function  TotalLines(): Int32;
    function  ScrollOffset(): Int32;
    procedure ScrollView(ADelta: Int32);
    procedure ScrollToBottom();
    procedure SetScrollOffset(AOffset: Int32);
    property  ScrollbackUsed: Int32 read FMaxScrollback;

    function  TakeResponse(): string;
    function  TakeBell(): Boolean;
    function  TakeChanged(): Boolean;

    property Cols: Int32 read FCols;
    property Rows: Int32 read FRows;
    property CursorX: Int32 read FCursorX;
    property CursorY: Int32 read FCursorY;
    property CursorVisible: Boolean read FCursorVisible write FCursorVisible;
    property AppCursorKeys: Boolean read FAppCursorKeys;
    property AppKeypad: Boolean read FAppKeypad;
    property BracketedPaste: Boolean read FBracketedPaste;
    property MouseMode: TMouseMode read FMouseMode;
    property MouseEncoding: TMouseEncoding read FMouseEncoding;
    // True when the application asked for mouse reports; the view must then
    // forward clicks instead of starting a text selection.
    property MouseTracking: Boolean read GetMouseTracking;
    property AltScreen: Boolean read FAltScreen;
    property Title: string read FTitle;
    property ReverseVideo: Boolean read FReverseVideo;

    property OnBell: TTermBellEvent read FOnBell write FOnBell;
    property OnTitle: TTermTitleEvent read FOnTitle write FOnTitle;
    property OnClipboard: TTermClipboardEvent read FOnClipboard write FOnClipboard;
  end;

implementation

uses
  Math;

const
  MaxParams = 32;

const
  // East Asian Wide (W) and Fullwidth (F) plus emoji presentation ranges,
  // sorted by Lo so they can be binary searched.
  WideRangesLo: array[0..116] of UInt32 = (
    $1100, $231A, $2329, $23E9, $23F0, $23F3, $25FD, $2614, $2648,
    $267F, $2693, $26A1, $26AA, $26BD, $26C4, $26CE, $26D4, $26EA,
    $26F2, $26F5, $26FA, $26FD, $2705, $270A, $2728, $274C, $274E,
    $2753, $2757, $2795, $27B0, $27BF, $2B1B, $2B50, $2B55, $2E80,
    $2E9B, $2F00, $2FF0, $3000, $3041, $3099, $3105, $3131, $3190,
    $31F0, $3220, $3250, $4E00, $A490, $A960, $AC00, $F900, $FE10,
    $FE30, $FE54, $FE68, $FF01, $FFE0, $16FE0, $16FF0, $17000, $18800,
    $18D00, $1B000, $1B132, $1B150, $1B155, $1B164, $1B170, $1F004, $1F0CF,
    $1F18E, $1F191, $1F200, $1F210, $1F240, $1F250, $1F260, $1F300, $1F32D,
    $1F337, $1F37E, $1F3A0, $1F3CF, $1F3E0, $1F3F4, $1F3F8, $1F440, $1F442,
    $1F4FF, $1F54B, $1F550, $1F57A, $1F595, $1F5A4, $1F5FB, $1F680, $1F6CC,
    $1F6D0, $1F6D5, $1F6DC, $1F6EB, $1F6F4, $1F7E0, $1F90C, $1F93C, $1F947,
    $1FA70, $1FA80, $1FA90, $1FABF, $1FACE, $1FAE0, $1FAF0, $20000, $30000
  );
  WideRangesHi: array[0..116] of UInt32 = (
    $115F, $231B, $232A, $23EC, $23F0, $23F3, $25FE, $2615, $2653,
    $267F, $2693, $26A1, $26AB, $26BE, $26C5, $26CE, $26D4, $26EA,
    $26F3, $26F5, $26FA, $26FD, $2705, $270B, $2728, $274C, $274E,
    $2755, $2757, $2797, $27B0, $27BF, $2B1C, $2B50, $2B55, $2E99,
    $2EF3, $2FD5, $2FFB, $303E, $3096, $30FF, $312F, $318E, $31E3,
    $321E, $3247, $4DBF, $A48C, $A4C6, $A97C, $D7A3, $FAFF, $FE19,
    $FE52, $FE66, $FE6B, $FF60, $FFE6, $16FE4, $16FF1, $187F7, $18CD5,
    $18D08, $1B122, $1B132, $1B152, $1B155, $1B167, $1B2FB, $1F004, $1F0CF,
    $1F18E, $1F19A, $1F202, $1F23B, $1F248, $1F251, $1F265, $1F320, $1F335,
    $1F37C, $1F393, $1F3CA, $1F3D3, $1F3F0, $1F3F4, $1F43E, $1F440, $1F4FC,
    $1F53D, $1F54E, $1F567, $1F57A, $1F596, $1F5A4, $1F64F, $1F6C5, $1F6CC,
    $1F6D2, $1F6D7, $1F6DF, $1F6EC, $1F6FC, $1F7EB, $1F93A, $1F945, $1F9FF,
    $1FA7C, $1FA88, $1FABD, $1FAC5, $1FADB, $1FAE8, $1FAF8, $2FFFD, $3FFFD
  );

function IsZeroWidth(ACode: UInt32): Boolean;
begin
  Result :=
    ((ACode >= $0300) and (ACode <= $036F)) or   // combining diacritics
    ((ACode >= $0483) and (ACode <= $0489)) or
    ((ACode >= $0591) and (ACode <= $05BD)) or
    (ACode = $05BF) or
    ((ACode >= $05C1) and (ACode <= $05C2)) or
    ((ACode >= $05C4) and (ACode <= $05C5)) or
    ((ACode >= $0610) and (ACode <= $061A)) or
    ((ACode >= $064B) and (ACode <= $065F)) or
    (ACode = $0670) or
    ((ACode >= $06D6) and (ACode <= $06DC)) or
    ((ACode >= $06DF) and (ACode <= $06E4)) or
    ((ACode >= $06E7) and (ACode <= $06E8)) or
    ((ACode >= $06EA) and (ACode <= $06ED)) or
    ((ACode >= $0711) and (ACode <= $0711)) or
    ((ACode >= $0730) and (ACode <= $074A)) or
    ((ACode >= $07A6) and (ACode <= $07B0)) or
    ((ACode >= $0900) and (ACode <= $0902)) or
    (ACode = $093A) or
    (ACode = $093C) or
    ((ACode >= $0941) and (ACode <= $0948)) or
    ((ACode >= $094D) and (ACode <= $094D)) or
    ((ACode >= $0951) and (ACode <= $0957)) or
    ((ACode >= $0962) and (ACode <= $0963)) or
    ((ACode >= $0E31) and (ACode <= $0E31)) or
    ((ACode >= $0E34) and (ACode <= $0E3A)) or
    ((ACode >= $0E47) and (ACode <= $0E4E)) or
    ((ACode >= $1AB0) and (ACode <= $1AFF)) or
    ((ACode >= $1DC0) and (ACode <= $1DFF)) or
    ((ACode >= $20D0) and (ACode <= $20F0)) or
    ((ACode >= $FE00) and (ACode <= $FE0F)) or   // variation selectors
    ((ACode >= $FE20) and (ACode <= $FE2F)) or
    (ACode = $200B) or (ACode = $200C) or (ACode = $200D) or
    (ACode = $2060) or
    ((ACode >= $FEFF) and (ACode <= $FEFF)) or
    ((ACode >= $1F3FB) and (ACode <= $1F3FF)) or  // emoji skin tones
    ((ACode >= $E0100) and (ACode <= $E01EF));
end;

function CodePointWidth(ACode: UInt32): Int32;
var
  lo, hi, mid: Int32;
begin
  // Zero width: combining marks, joiners and variation selectors.
  if IsZeroWidth(ACode) then Exit(0);

  // East Asian Wide / Fullwidth ranges (Unicode 15), including emoji.
  lo := 0;
  hi := High(WideRangesLo);
  while lo <= hi do
  begin
    mid := (lo + hi) div 2;
    if ACode < WideRangesLo[mid] then
      hi := mid - 1
    else if ACode > WideRangesHi[mid] then
      lo := mid + 1
    else
      Exit(2);
  end;
  Result := 1;
end;

constructor TTerminalEmulator.Create(ACols, ARows: Int32;
  AMaxScrollback: Int32);
begin
  inherited Create();
  FCols := Max(1, ACols);
  FRows := Max(1, ARows);
  FMaxScrollback := Max(0, AMaxScrollback);
  FOnBell := nil;
  FOnTitle := nil;
  FOnClipboard := nil;
  AllocScreen(FCols, FRows);
  Reset();
end;

destructor TTerminalEmulator.Destroy();
begin
  inherited Destroy();
end;

procedure TTerminalEmulator.ResetPen();
begin
  FillByte(FPen, SizeOf(FPen), 0);
  FPen.FG.Kind := tckDefault;
  FPen.BG.Kind := tckDefault;
end;

function TTerminalEmulator.NewLine(): TTermLine;
begin
  SetLength(Result, FCols);
end;

procedure TTerminalEmulator.AllocScreen(ACols, ARows: Int32);
var
  i: Int32;
begin
  SetLength(FLines, ARows);
  SetLength(FLinesWrapped, ARows);
  for i := 0 to ARows - 1 do
  begin
    FLines[i] := NewLine();
    FLinesWrapped[i] := False;
  end;
  SetLength(FSavedLines, 0);
  SetLength(FSavedLinesWrapped, 0);
  SetLength(FTabStops, ACols);
end;

procedure TTerminalEmulator.Reset();
var
  i: Int32;
begin
  SetLength(FLines, FRows);
  SetLength(FLinesWrapped, FRows);
  for i := 0 to FRows - 1 do
  begin
    FLines[i] := NewLine();
    FLinesWrapped[i] := False;
  end;
  FCursorX := 0;
  FCursorY := 0;
  FSavedCursorX := 0;
  FSavedCursorY := 0;
  FSavedPen := FPen;
  FViewOffset := 0;
  FCursorVisible := True;
  FScrollTop := 0;
  FScrollBottom := FRows - 1;
  FOriginMode := False;
  FAutoWrap := True;
  FWrapPending := False;
  FInsertMode := False;
  FAppCursorKeys := False;
  FAppKeypad := False;
  FBracketedPaste := False;
  FNewLineMode := False;
  FReverseVideo := False;
  FAltScreen := False;
  FState := stGround;
  FParamCount := 0;
  FParamDigits := False;
  FPrivate := 0;
  FIntermediates := '';
  FOSCBuf := '';
  FG0Special := False;
  FG1Special := False;
  FShiftOut := False;
  FMouseMode := tmmNone;
  FMouseEncoding := tmeX10;
  FUtf8Need := 0;
  FUtf8Have := 0;
  FTitle := '';
  FResponse := '';
  FBell := False;
  FChanged := True;
  ResetPen();
  ResetTabStops();
end;

procedure TTerminalEmulator.ResetTabStops();
var
  i: Int32;
begin
  SetLength(FTabStops, FCols);
  for i := 0 to FCols - 1 do
    FTabStops[i] := (i > 0) and ((i mod 8) = 0);
end;

procedure TTerminalEmulator.Clear();
begin
  Reset();
end;

function TTerminalEmulator.VisibleTop(): Int32;
begin
  Result := Length(FLines) - FRows;
  if Result < 0 then Result := 0;
end;

function TTerminalEmulator.GetScreenRow(AY: Int32): Int32;
begin
  Result := VisibleTop() + AY;
end;

function TTerminalEmulator.CursorLine(): TTermLine;
begin
  Result := FLines[GetScreenRow(FCursorY)];
end;

procedure TTerminalEmulator.ClearLine(ALine: TTermLine; AX1, AX2: Int32);
var
  i: Int32;
begin
  if AX1 < 0 then AX1 := 0;
  if AX2 >= FCols then AX2 := FCols - 1;
  for i := AX1 to AX2 do
  begin
    ALine[i].Code := 0;
    ALine[i].Attr := FPen;
    ALine[i].Flags := [];
    ALine[i].CombCount := 0;
    ALine[i].Attr.FG.Kind := tckDefault;
    ALine[i].Attr.FG.Value := 0;
    ALine[i].Attr.Bold := False;
    ALine[i].Attr.Italic := False;
    ALine[i].Attr.Underline := False;
    ALine[i].Attr.Reverse := False;
    ALine[i].Attr.Strike := False;
  end;
end;

procedure TTerminalEmulator.ClearScreenLines(AX1, AX2: Int32);
var
  y, top: Int32;
begin
  top := GetScreenRow(0);
  for y := 0 to FRows - 1 do
    ClearRow(y, AX1, AX2);
end;

// Clear cells of a viewport row. Erasing a whole row also drops its "continues
// on the next row" marker; otherwise a previously wrapped row that has been
// rewritten keeps claiming the row below it as part of the same logical line.
procedure TTerminalEmulator.ClearRow(AY, AX1, AX2: Int32);
var
  idx: Int32;
begin
  idx := GetScreenRow(AY);
  if (idx < 0) or (idx >= Length(FLines)) then Exit;
  ClearLine(FLines[idx], AX1, AX2);
  if (AX1 <= 0) and (AX2 >= FCols - 1) and (idx < Length(FLinesWrapped)) then
    FLinesWrapped[idx] := False;
end;

procedure TTerminalEmulator.EnsureScrollable();
begin
  // The array is dynamic and viewport is anchored to the end.
end;

procedure TTerminalEmulator.NewlineWithScroll();
begin
  if FCursorY = FScrollBottom then
    ScrollUpRegion(1)
  else if FCursorY < FRows - 1 then
    Inc(FCursorY);
  FWrapPending := False;
end;

procedure TTerminalEmulator.ScrollUpRegion(ACount: Int32);
var
  i, j, topIdx, botIdx: Int32;
  blank: TTermLine;
begin
  if ACount <= 0 then Exit;
  if ACount > (FScrollBottom - FScrollTop + 1) then
    ACount := FScrollBottom - FScrollTop + 1;
  if (FScrollTop = 0) and (FScrollBottom = FRows - 1) and (FAltScreen = False) then
  begin
    // Full-screen scroll: move lines into scrollback by shifting the window.
    for i := 1 to ACount do
    begin
      blank := NewLine();
      if Length(FLines) > 0 then
      begin
        // Drop the oldest line when over the scrollback limit.
        if (Length(FLines) - FRows) >= FMaxScrollback then
        begin
          for j := 0 to Length(FLines) - 2 do
          begin
            FLines[j] := FLines[j + 1];
            FLinesWrapped[j] := FLinesWrapped[j + 1];
          end;
          FLines[Length(FLines) - 1] := blank;
          FLinesWrapped[Length(FLines) - 1] := False;
        end
        else
        begin
          SetLength(FLines, Length(FLines) + 1);
          SetLength(FLinesWrapped, Length(FLinesWrapped) + 1);
          FLines[Length(FLines) - 1] := blank;
          FLinesWrapped[Length(FLinesWrapped) - 1] := False;
        end;
      end;
    end;
    Exit;
  end;

  topIdx := GetScreenRow(FScrollTop);
  botIdx := GetScreenRow(FScrollBottom);
  for i := FScrollTop to FScrollBottom - ACount do
  begin
    FLines[GetScreenRow(i)] := FLines[GetScreenRow(i + ACount)];
    FLinesWrapped[GetScreenRow(i)] := FLinesWrapped[GetScreenRow(i + ACount)];
  end;
  for i := FScrollBottom - ACount + 1 to FScrollBottom do
  begin
    if i <= FScrollBottom then
    begin
      FLines[GetScreenRow(i)] := NewLine();
      FLinesWrapped[GetScreenRow(i)] := False;
    end;
  end;
  FChanged := True;
  if topIdx < 0 then topIdx := 0;
  if botIdx < 0 then botIdx := 0;
end;

procedure TTerminalEmulator.ScrollDownRegion(ACount: Int32);
var
  i: Int32;
begin
  if ACount <= 0 then Exit;
  if ACount > (FScrollBottom - FScrollTop + 1) then
    ACount := FScrollBottom - FScrollTop + 1;
  for i := FScrollBottom downto FScrollTop + ACount do
  begin
    FLines[GetScreenRow(i)] := FLines[GetScreenRow(i - ACount)];
    FLinesWrapped[GetScreenRow(i)] := FLinesWrapped[GetScreenRow(i - ACount)];
  end;
  for i := FScrollTop to FScrollTop + ACount - 1 do
  begin
    FLines[GetScreenRow(i)] := NewLine();
    FLinesWrapped[GetScreenRow(i)] := False;
  end;
  FChanged := True;
end;

procedure TTerminalEmulator.ScrollFullUp(ACount: Int32);
begin
  ScrollUpRegion(ACount);
end;

procedure TTerminalEmulator.ReverseIndex();
begin
  if FCursorY = FScrollTop then
    ScrollDownRegion(1)
  else if FCursorY > 0 then
    Dec(FCursorY);
  FWrapPending := False;
end;

procedure TTerminalEmulator.SetCursor(AX, AY: Int32);
begin
  if AX < 0 then AX := 0;
  if AX >= FCols then AX := FCols - 1;
  if AY < 0 then AY := 0;
  if AY >= FRows then AY := FRows - 1;
  FCursorX := AX;
  FCursorY := AY;
  FWrapPending := False;
  FChanged := True;
end;

procedure TTerminalEmulator.SaveCursor();
begin
  FSavedCursorX := FCursorX;
  FSavedCursorY := FCursorY;
  FSavedPen := FPen;
end;

procedure TTerminalEmulator.RestoreCursor();
begin
  FCursorX := FSavedCursorX;
  FCursorY := FSavedCursorY;
  if FCursorX >= FCols then FCursorX := FCols - 1;
  if FCursorY >= FRows then FCursorY := FRows - 1;
  FPen := FSavedPen;
  FWrapPending := False;
end;

procedure TTerminalEmulator.EraseCell(ACellIndex: Int32);
var
  line: TTermLine;
begin
  line := CursorLine();
  if (ACellIndex >= 0) and (ACellIndex < FCols) then
  begin
    line[ACellIndex].Code := 0;
    line[ACellIndex].Attr := FPen;
    line[ACellIndex].Flags := [];
    line[ACellIndex].CombCount := 0;
  end;
end;

// DEC Special Graphics: the ASCII range is remapped to line drawing and
// symbols. Used by TUI programs that draw boxes with ESC ( 0.
function TTerminalEmulator.TranslateCharset(AChar: UInt32): UInt32;
var
  special: Boolean;
begin
  special := FG1Special;
  if not FShiftOut then
    special := FG0Special;
  if not special then
    Exit(AChar);

  case AChar of
    $5F: Result := $00A0;  // blank
    $60: Result := $25C6;  // ◆
    $61: Result := $2592;  // ▒
    $62: Result := $2409;  // ␉
    $63: Result := $240C;  // ␌
    $64: Result := $240D;  // ␍
    $65: Result := $240A;  // ␊
    $66: Result := $00B0;  // °
    $67: Result := $00B1;  // ±
    $68: Result := $2424;  // ␤
    $69: Result := $240B;  // ␋
    $6A: Result := $2518;  // ┘
    $6B: Result := $2510;  // ┐
    $6C: Result := $250C;  // ┌
    $6D: Result := $2514;  // └
    $6E: Result := $253C;  // ┼
    $6F: Result := $23BA;  // ⎺
    $70: Result := $23BB;  // ⎻
    $71: Result := $2500;  // ─
    $72: Result := $23BC;  // ⎼
    $73: Result := $23BD;  // ⎽
    $74: Result := $251C;  // ├
    $75: Result := $2524;  // ┤
    $76: Result := $2534;  // ┴
    $77: Result := $252C;  // ┬
    $78: Result := $2502;  // │
    $79: Result := $2264;  // ≤
    $7A: Result := $2265;  // ≥
    $7B: Result := $03C0;  // π
    $7C: Result := $2260;  // ≠
    $7D: Result := $00A3;  // £
    $7E: Result := $00B7;  // ·
  else
    Result := AChar;
  end;
end;

procedure TTerminalEmulator.PutChar(AChar: UInt32);
var
  line: TTermLine;
  w, x, y, row: Int32;
begin
  if not FAutoWrap then
    FWrapPending := False;

  if FWrapPending then
  begin
    if FAutoWrap then
    begin
      y := VisibleTop() + FCursorY;
      if (y >= 0) and (y < Length(FLinesWrapped)) then
        FLinesWrapped[y] := True;
      FCursorX := 0;
      NewlineWithScroll();
    end;
    FWrapPending := False;
  end;

  AChar := TranslateCharset(AChar);

  w := CodePointWidth(AChar);
  if w = 0 then
  begin
    // Combining mark: attach it to the preceding cell so the column count
    // stays the same as the base character.
    AttachCombining(AChar);
    Exit;
  end;
  if w < 1 then w := 1;

  line := CursorLine();
  x := FCursorX;
  y := FCursorY;

  if FInsertMode and (x + w < FCols) then
  begin
    Move(line[x], line[x + w], (FCols - x - w) * SizeOf(TTermCell));
  end;

  if x + w > FCols then
  begin
    if FAutoWrap then
    begin
      y := VisibleTop() + FCursorY;
      if (y >= 0) and (y < Length(FLinesWrapped)) then
        FLinesWrapped[y] := True;
      FCursorX := 0;
      NewlineWithScroll();
      line := CursorLine();
      x := 0;
      y := FCursorY;
    end
    else
      x := FCols - w;
  end;

  // Writing from column 0 starts a new logical line in this row; drop any
  // stale wrap marker left over from a longer previous layout.
  if x = 0 then
  begin
    row := VisibleTop() + y;
    if (row >= 0) and (row < Length(FLinesWrapped)) then
      FLinesWrapped[row] := False;
  end;

  line[x].Code := AChar;
  line[x].Attr := FPen;
  line[x].Flags := [];
  line[x].CombCount := 0;
  if w = 2 then
  begin
    line[x].Flags := [cfWideLead];
    if x + 1 < FCols then
    begin
      line[x + 1].Code := 0;
      line[x + 1].Attr := FPen;
      line[x + 1].Flags := [cfWideTail];
      line[x + 1].CombCount := 0;
    end;
  end;

  Inc(x, w);
  if x >= FCols then
  begin
    x := FCols - 1;
    FWrapPending := True;
  end;
  FCursorX := x;
  FChanged := True;
end;

procedure TTerminalEmulator.PutString(const AText: string);
var
  i: Int32;
begin
  for i := 0 to Length(AText) - 1 do
    PutChar(AText[i]);
end;

// Attach a combining mark to the cell before the cursor, so it keeps the
// width of its base character instead of consuming a column of its own.
procedure TTerminalEmulator.AttachCombining(AChar: UInt32);
var
  x, row: Int32;
  line: TTermLine;
begin
  x := FCursorX - 1;
  row := VisibleTop() + FCursorY;

  // Cursor at column 0 means the base character sits at the end of the
  // previous row (auto-wrap already moved us here).
  if x < 0 then
  begin
    if row <= 0 then Exit;
    Dec(row);
    line := FLines[row];
    if Length(line) = 0 then Exit;
    x := Length(line) - 1;
  end
  else
  begin
    line := CursorLine();
    if (x < Length(line)) and (cfWideTail in line[x].Flags) then
      Dec(x);
  end;

  if (x < 0) or (x >= Length(line)) then Exit;
  if line[x].Code = 0 then Exit;
  if line[x].CombCount >= MaxCombiningMarks then Exit;

  line[x].Comb[line[x].CombCount] := AChar;
  Inc(line[x].CombCount);
  FLines[row] := line;
  FChanged := True;
end;

procedure TTerminalEmulator.DoTab();
var
  x: Int32;
begin
  x := FCursorX + 1;
  while (x < FCols) and (not FTabStops[x]) do
    Inc(x);
  if x >= FCols then x := FCols - 1;
  FCursorX := x;
  FWrapPending := False;
end;

procedure TTerminalEmulator.DoBackTab();
var
  x: Int32;
begin
  x := FCursorX - 1;
  while (x > 0) and (not FTabStops[x]) do
    Dec(x);
  if x < 0 then x := 0;
  FCursorX := x;
  FWrapPending := False;
end;

function TTerminalEmulator.Param(AIndex, ADefault: Int32): Int32;
begin
  if (AIndex >= 0) and (AIndex < FParamCount) then
  begin
    Result := FParams[AIndex];
    if Result = 0 then
      Result := ADefault;
  end
  else
    Result := ADefault;
end;

procedure TTerminalEmulator.ApplySgrColor(AIsForeground: Boolean;
  ACodeIndex: Int32; out AUsed: Int32);
var
  mode, r, g, b, idx: Int32;
  col: TTermColor;
begin
  AUsed := 1;
  mode := Param(ACodeIndex + 1, 0);
  if mode = 2 then
  begin
    // 24-bit TrueColor: 38;2;R;G;B
    r := Param(ACodeIndex + 2, 0);
    g := Param(ACodeIndex + 3, 0);
    b := Param(ACodeIndex + 4, 0);
    col.Kind := tckRGB;
    col.Value := ((r and $FF) shl 16) or ((g and $FF) shl 8) or (b and $FF);
    AUsed := 5;
  end
  else if mode = 5 then
  begin
    // 256-color palette: 38;5;index
    idx := Param(ACodeIndex + 2, 0);
    col.Kind := tckIndexed;
    col.Value := idx and $FF;
    AUsed := 3;
  end
  else
  begin
    col.Kind := tckDefault;
    col.Value := 0;
    AUsed := 1;
  end;

  if AIsForeground then
    FPen.FG := col
  else
    FPen.BG := col;
end;

procedure TTerminalEmulator.ExecuteSgr();
var
  i, code, used: Int32;
begin
  if FParamCount = 0 then
  begin
    ResetPen();
    Exit;
  end;

  i := 0;
  while i < FParamCount do
  begin
    code := FParams[i];
    case code of
      0: ResetPen();
      1: FPen.Bold := True;
      2: FPen.Dim := True;
      3: FPen.Italic := True;
      4: FPen.Underline := True;
      5, 6: FPen.Blink := True;
      7: FPen.Reverse := True;
      8: FPen.Hidden := True;
      9: FPen.Strike := True;
      22: begin FPen.Bold := False; FPen.Dim := False; end;
      23: FPen.Italic := False;
      24: FPen.Underline := False;
      25: FPen.Blink := False;
      27: FPen.Reverse := False;
      28: FPen.Hidden := False;
      29: FPen.Strike := False;
      30..37:
        begin
          FPen.FG.Kind := tckIndexed;
          FPen.FG.Value := code - 30;
        end;
      38:
        begin
          ApplySgrColor(True, i, used);
          Inc(i, used - 1);
        end;
      39:
        begin
          FPen.FG.Kind := tckDefault;
          FPen.FG.Value := 0;
        end;
      40..47:
        begin
          FPen.BG.Kind := tckIndexed;
          FPen.BG.Value := code - 40;
        end;
      48:
        begin
          ApplySgrColor(False, i, used);
          Inc(i, used - 1);
        end;
      49:
        begin
          FPen.BG.Kind := tckDefault;
          FPen.BG.Value := 0;
        end;
      90..97:
        begin
          FPen.FG.Kind := tckIndexed;
          FPen.FG.Value := code - 90 + 8;
        end;
      100..107:
        begin
          FPen.BG.Kind := tckIndexed;
          FPen.BG.Value := code - 100 + 8;
        end;
    end;
    Inc(i);
  end;
end;

procedure TTerminalEmulator.ExecuteCsi();
var
  n, m, top, bot, y, x: Int32;
  line: TTermLine;
begin
  // '>' '<' '=' introduce non-standard sequences (XTMODKEYS, XTQMODKEYS,
  // keypad mode). They are not SGR or cursor commands, so ignore them whole.
  // Treating ESC[>4;1m as SGR used to switch on underline, which painted a
  // hairline under every cell (opencode enables it at startup).
  if (FPrivate = Ord('>')) or (FPrivate = Ord('<')) or (FPrivate = Ord('=')) then
    Exit;

  if FPrivate = Ord('?') then
  begin
    // DEC Private Mode Set/Reset
    n := Param(0, 0);
    case FFinalByte of
      Ord('h'):
        case n of
          1: FAppCursorKeys := True;
          7: FAutoWrap := True;
          9: FMouseMode := tmmX10;
          25: FCursorVisible := True;
          47, 1047, 1049: EnterAltScreen(n = 1049);
          1000: FMouseMode := tmmNormal;
          1001: FMouseMode := tmmNormal;   // highlight tracking: same reports
          1002: FMouseMode := tmmButtonEvent;
          1003: FMouseMode := tmmAnyEvent;
          1005: FMouseEncoding := tmeUtf8;
          1006: FMouseEncoding := tmeSGR;
          1015: FMouseEncoding := tmeUrxvt;
          2004: FBracketedPaste := True;
        end;
      Ord('l'):
        case n of
          1: FAppCursorKeys := False;
          7: FAutoWrap := False;
          9, 1000, 1001, 1002, 1003: FMouseMode := tmmNone;
          25: FCursorVisible := False;
          47, 1047, 1049: LeaveAltScreen();
          1005, 1006, 1015: FMouseEncoding := tmeX10;
          2004: FBracketedPaste := False;
        end;
    end;
    Exit;
  end;

  case FFinalByte of
    Ord('@'): // ICH — Insert characters
      begin
        n := Param(0, 1);
        line := CursorLine();
        if FCursorX + n < FCols then
        begin
          Move(line[FCursorX], line[FCursorX + n], (FCols - FCursorX - n) * SizeOf(TTermCell));
          ClearRow(FCursorY, FCursorX, FCursorX + n - 1);
        end
        else
          ClearRow(FCursorY, FCursorX, FCols - 1);
      end;
    Ord('A'): // CUU — Cursor up
      SetCursor(FCursorX, FCursorY - Param(0, 1));
    Ord('B'), Ord('e'): // CUD — Cursor down
      SetCursor(FCursorX, FCursorY + Param(0, 1));
    Ord('C'), Ord('a'): // CUF — Cursor forward
      SetCursor(FCursorX + Param(0, 1), FCursorY);
    Ord('D'): // CUB — Cursor back
      SetCursor(FCursorX - Param(0, 1), FCursorY);
    Ord('E'): // CNL — Cursor next line
      SetCursor(0, FCursorY + Param(0, 1));
    Ord('F'): // CPL — Cursor preceding line
      SetCursor(0, FCursorY - Param(0, 1));
    Ord('G'), Ord('`'): // CHA — Cursor horizontal absolute
      SetCursor(Param(0, 1) - 1, FCursorY);
    Ord('H'), Ord('f'): // CUP — Cursor position
      SetCursor(Param(1, 1) - 1, Param(0, 1) - 1);
    Ord('I'): // CHT — Cursor horizontal tab
      begin
        n := Param(0, 1);
        while n > 0 do
        begin
          DoTab();
          Dec(n);
        end;
      end;
    Ord('J'): // ED — Erase in display
      begin
        n := Param(0, 0);
        case n of
          0: // from cursor to end of screen
            begin
              ClearRow(FCursorY, FCursorX, FCols - 1);
              top := GetScreenRow(0);
              for y := FCursorY + 1 to FRows - 1 do
                ClearRow(y, 0, FCols - 1);
            end;
          1: // from beginning to cursor
            begin
              top := GetScreenRow(0);
              for y := 0 to FCursorY - 1 do
                ClearRow(y, 0, FCols - 1);
              ClearRow(FCursorY, 0, FCursorX);
            end;
          2, 3: // clear entire display
            ClearScreenLines(0, FCols - 1);
        end;
        FChanged := True;
      end;
    Ord('K'): // EL — Erase in line
      begin
        n := Param(0, 0);
        case n of
          0: ClearRow(FCursorY, FCursorX, FCols - 1);
          1: ClearRow(FCursorY, 0, FCursorX);
          2: ClearRow(FCursorY, 0, FCols - 1);
        end;
        FChanged := True;
      end;
    Ord('L'): // IL — Insert lines
      begin
        n := Param(0, 1);
        if (FCursorY >= FScrollTop) and (FCursorY <= FScrollBottom) then
        begin
          top := FScrollTop;
          FScrollTop := FCursorY;
          ScrollDownRegion(n);
          FScrollTop := top;
        end;
      end;
    Ord('M'): // DL — Delete lines
      begin
        n := Param(0, 1);
        if (FCursorY >= FScrollTop) and (FCursorY <= FScrollBottom) then
        begin
          top := FScrollTop;
          FScrollTop := FCursorY;
          ScrollUpRegion(n);
          FScrollTop := top;
        end;
      end;
    Ord('P'): // DCH — Delete characters
      begin
        n := Param(0, 1);
        line := CursorLine();
        if FCursorX + n < FCols then
        begin
          Move(line[FCursorX + n], line[FCursorX], (FCols - FCursorX - n) * SizeOf(TTermCell));
          ClearRow(FCursorY, FCols - n, FCols - 1);
        end
        else
          ClearRow(FCursorY, FCursorX, FCols - 1);
        FChanged := True;
      end;
    Ord('S'): // SU — Scroll up
      ScrollUpRegion(Param(0, 1));
    Ord('T'): // SD — Scroll down
      ScrollDownRegion(Param(0, 1));
    Ord('X'): // ECH — Erase character
      begin
        n := Param(0, 1);
        ClearRow(FCursorY, FCursorX, FCursorX + n - 1);
      end;
    Ord('Z'): // CBT — Cursor back tab
      begin
        n := Param(0, 1);
        while n > 0 do
        begin
          DoBackTab();
          Dec(n);
        end;
      end;
    Ord('d'): // VPA — Line position absolute
      SetCursor(FCursorX, Param(0, 1) - 1);
    Ord('m'): // SGR
      ExecuteSgr();
    Ord('r'): // DECSTBM — Set top and bottom margins
      begin
        top := Param(0, 1) - 1;
        bot := Param(1, FRows) - 1;
        if top < 0 then top := 0;
        if bot >= FRows then bot := FRows - 1;
        if top < bot then
        begin
          FScrollTop := top;
          FScrollBottom := bot;
          SetCursor(0, 0);
        end;
      end;
    Ord('s'): // Save cursor
      SaveCursor();
    Ord('u'): // Restore cursor
      RestoreCursor();
    Ord('c'): // Device attributes
      FResponse := FResponse + #27'[?1;2c';
    Ord('n'): // DSR
      if Param(0, 0) = 6 then
        FResponse := FResponse + Format(#27'[%d;%dR', [FCursorY + 1, FCursorX + 1]);
  end;
end;

procedure TTerminalEmulator.HandleOscDispatch();
var
  semi: Int32;
  cmd, arg: string;
begin
  semi := Pos(';', FOSCBuf);
  if semi >= 0 then
  begin
    cmd := Copy(FOSCBuf, 0, semi);
    arg := Copy(FOSCBuf, semi + 1, Length(FOSCBuf) - semi - 1);
  end
  else
  begin
    cmd := FOSCBuf;
    arg := '';
  end;

  // OSC 0 / 2: set window/icon title
  if (cmd = '0') or (cmd = '2') then
  begin
    FTitle := arg;
    if Assigned(FOnTitle) then
      FOnTitle(Self, FTitle);
  end
  // OSC 52: clipboard
  else if (cmd = '52') and Assigned(FOnClipboard) then
    FOnClipboard(Self, arg);
end;

procedure TTerminalEmulator.HandleOsc();
begin
  HandleOscDispatch();
  FOSCBuf := '';
end;

procedure TTerminalEmulator.HandleControl(AByte: Byte);
begin
  case AByte of
    $07: // BEL
      begin
        FBell := True;
        if Assigned(FOnBell) then
          FOnBell(Self);
      end;
    $08: // BS
      if FCursorX > 0 then
      begin
        Dec(FCursorX);
        FWrapPending := False;
      end;
    $09: // HT
      DoTab();
    $0A, $0B, $0C: // LF, VT, FF
      begin
        NewlineWithScroll();
        if FNewLineMode then
          FCursorX := 0;
      end;
    $0D: // CR
      begin
        FCursorX := 0;
        FWrapPending := False;
      end;
    $0E: FShiftOut := True;   // SO — select G1
    $0F: FShiftOut := False;  // SI — select G0
  end;
end;

procedure TTerminalEmulator.HandleEscape(AByte: Byte);
begin
  case AByte of
    Ord('['):
      begin
        FState := stCsi;
        FParamCount := 0;
        FParamDigits := False;
        FPrivate := 0;
        FIntermediates := '';
        FillByte(FParams, SizeOf(FParams), 0);
      end;
    Ord(']'):
      begin
        FState := stOsc;
        FOSCBuf := '';
      end;
    Ord('='): // DECKPAM — Application Keypad
      begin
        FAppKeypad := True;
        FState := stGround;
      end;
    Ord('>'): // DECKPNM — Normal Keypad
      begin
        FAppKeypad := False;
        FState := stGround;
      end;
    Ord('7'): // DECSC — Save Cursor
      begin
        SaveCursor();
        FState := stGround;
      end;
    Ord('8'): // DECRC — Restore Cursor
      begin
        RestoreCursor();
        FState := stGround;
      end;
    Ord('M'): // RI — Reverse Index
      begin
        ReverseIndex();
        FState := stGround;
      end;
    Ord('E'): // NEL — Next Line
      begin
        FCursorX := 0;
        NewlineWithScroll();
        FState := stGround;
      end;
    Ord('c'): // RIS — Reset to Initial State
      begin
        Reset();
        FState := stGround;
      end;
    else
      FState := stGround;
  end;
end;

procedure TTerminalEmulator.HandleCsiByte(AByte: Byte);
begin
  if (AByte >= Ord('0')) and (AByte <= Ord('9')) then
  begin
    if FParamCount = 0 then FParamCount := 1;
    FParams[FParamCount - 1] := FParams[FParamCount - 1] * 10 + (AByte - Ord('0'));
    FParamDigits := True;
  end
  else if AByte = Ord(';') then
  begin
    if FParamCount < MaxParams then
      Inc(FParamCount);
    FParamDigits := False;
  end
  else if ((AByte = Ord('?')) or (AByte = Ord('>')) or (AByte = Ord('<')) or (AByte = Ord('='))) and
          (FParamCount = 0) and (not FParamDigits) then
  begin
    FPrivate := AByte;
  end
  else if (AByte >= $20) and (AByte <= $2F) then
  begin
    FIntermediates := FIntermediates + Chr(AByte);
  end
  else if (AByte >= $40) and (AByte <= $7E) then
  begin
    FFinalByte := AByte;
    ExecuteCsi();
    FState := stGround;
  end
  else
    FState := stGround;
end;

procedure TTerminalEmulator.AddUtf8Byte(AByte: Byte);
begin
  if FUtf8Need = 0 then
  begin
    if (AByte and $80) = 0 then
      PutChar(AByte)
    else if (AByte and $E0) = $C0 then
    begin
      FUtf8Code := AByte and $1F;
      FUtf8Need := 1;
      FUtf8Have := 0;
    end
    else if (AByte and $F0) = $E0 then
    begin
      FUtf8Code := AByte and $0F;
      FUtf8Need := 2;
      FUtf8Have := 0;
    end
    else if (AByte and $F8) = $F0 then
    begin
      FUtf8Code := AByte and $07;
      FUtf8Need := 3;
      FUtf8Have := 0;
    end;
  end
  else
  begin
    if (AByte and $C0) = $80 then
    begin
      FUtf8Code := (FUtf8Code shl 6) or (AByte and $3F);
      Inc(FUtf8Have);
      if FUtf8Have = FUtf8Need then
      begin
        PutChar(FUtf8Code);
        FUtf8Need := 0;
      end;
    end
    else
    begin
      // UTF-8 decoding error: drop pending and restart on current byte
      FUtf8Need := 0;
      AddUtf8Byte(AByte);
    end;
  end;
end;

procedure TTerminalEmulator.FeedByte(AByte: Byte);
begin
  case FState of
    stGround:
      begin
        if AByte = $1B then
        begin
          FState := stEscape;
          FIntermediates := '';
        end
        else if AByte < $20 then
          HandleControl(AByte)
        else if AByte = $7F then
        begin
          // ignore DEL
        end
        else
          AddUtf8Byte(AByte);
      end;
    stEscape:
      begin
        if (AByte = Ord('(')) or (AByte = Ord(')')) or (AByte = Ord('*'))
          or (AByte = Ord('+')) or (AByte = Ord('#')) then
          FIntermediates := Chr(AByte)
        else if FIntermediates <> '' then
        begin
          // Character set designation: ESC ( X selects G0, ESC ) X selects G1.
          // '0' is DEC Special Graphics; 'B' (and anything else) is ASCII.
          if (FIntermediates = '(') or (FIntermediates = ')') or
             (FIntermediates = '*') or (FIntermediates = '+') then
          begin
            if (FIntermediates = '(') or (FIntermediates = '*') then
              FG0Special := (AByte = Ord('0'))
            else
              FG1Special := (AByte = Ord('0'));
          end;
          FState := stGround;
          FIntermediates := '';
        end
        else
          HandleEscape(AByte);
      end;
    stCsi:
      begin
        HandleCsiByte(AByte);
      end;
    stOsc:
      begin
        if AByte = $07 then
        begin
          HandleOsc();
          FState := stGround;
        end
        else if AByte = $1B then
          FState := stOscEsc
        else if Length(FOSCBuf) < 4096 then
          FOSCBuf := FOSCBuf + Chr(AByte);
      end;
    stOscEsc:
      begin
        if AByte = Ord('\') then
        begin
          HandleOsc();
          FState := stGround;
        end
        else
        begin
          FState := stGround;
          FeedByte(AByte);
        end;
      end;
  end;
end;

procedure TTerminalEmulator.Feed(ABuffer: PByte; ACount: Int32);
var
  i: Int32;
begin
  for i := 0 to ACount - 1 do
    FeedByte((ABuffer + i)^);
end;

procedure TTerminalEmulator.Feed(const AData: string);
begin
  if Length(AData) > 0 then
    Feed(PByte(PChar(AData)), Length(AData));
end;

procedure TTerminalEmulator.EnterAltScreen(AClear: Boolean);
var
  i: Int32;
begin
  if FAltScreen then Exit;
  FAltCursorX := FCursorX;
  FAltCursorY := FCursorY;
  SetLength(FSavedLines, Length(FLines));
  SetLength(FSavedLinesWrapped, Length(FLinesWrapped));
  for i := 0 to High(FLines) do
  begin
    SetLength(FSavedLines[i], Length(FLines[i]));
    if Length(FLines[i]) > 0 then
      Move(FLines[i][0], FSavedLines[i][0], Length(FLines[i]) * SizeOf(TTermCell));
    FSavedLinesWrapped[i] := FLinesWrapped[i];
  end;
  FLines := nil;
  FLinesWrapped := nil;
  SetLength(FLines, FRows);
  SetLength(FLinesWrapped, FRows);
  for i := 0 to FRows - 1 do
  begin
    FLines[i] := NewLine();
    FLinesWrapped[i] := False;
  end;
  FAltScreen := True;
  FCursorX := 0;
  FCursorY := 0;
  FScrollTop := 0;
  FScrollBottom := FRows - 1;
  FViewOffset := 0;
  if AClear then
    ClearScreenLines(0, FCols - 1);
  FChanged := True;
end;

procedure TTerminalEmulator.LeaveAltScreen();
var
  i: Int32;
begin
  if not FAltScreen then Exit;
  FLines := nil;
  FLinesWrapped := nil;
  SetLength(FLines, Length(FSavedLines));
  SetLength(FLinesWrapped, Length(FSavedLinesWrapped));
  for i := 0 to High(FSavedLines) do
  begin
    FLines[i] := FSavedLines[i];
    FLinesWrapped[i] := FSavedLinesWrapped[i];
  end;
  SetLength(FSavedLines, 0);
  SetLength(FSavedLinesWrapped, 0);
  FAltScreen := False;
  FCursorX := FAltCursorX;
  FCursorY := FAltCursorY;
  if FCursorX >= FCols then FCursorX := FCols - 1;
  if FCursorY >= FRows then FCursorY := FRows - 1;
  FScrollTop := 0;
  FScrollBottom := FRows - 1;
  FChanged := True;
end;

procedure TTerminalEmulator.Resize(ACols, ARows: Int32; AReflowScreen: Boolean = True);
var
  i, idx, k, paraStart, paraEnd: Int32;
  absCursorX, absCursorY: Int32;
  cursorParaStart: Int32;
  cellWidth: Int32;
  newCursorLine, newCursorCol: Int32;
  logicalCells: array of TTermCell;
  cellCount, chunkStart, chunkLen: Int32;
  cursorCharOffset, currentCellOffset: Int32;
  cursorFound: Boolean;
  newLines: array of TTermLine;
  newWrapped: array of Boolean;
  totalNew, bufTotalLines, availAfter, maxTrim, trimCount: Int32;
  logicalPhysicalLines, firstNewChunk: Int32;
  chunkIdx, totalChunks, neededChunks, cursorRelChunk, cursorRelCol: Int32;

  function LineContentLen(const ALine: TTermLine): Int32;
  var
    k: Int32;
  begin
    for k := High(ALine) downto 0 do
    begin
      if ALine[k].Code <> 0 then
      begin
        Result := k + 1;
        // Keep the continuation cell of a wide character so reflow does not
        // split a two-cell glyph.
        if (cfWideLead in ALine[k].Flags) and (k + 1 <= High(ALine)) then
          Inc(Result);
        Exit;
      end;
      if ALine[k].Attr.BG.Kind <> tckDefault then
        Exit(k + 1);
    end;
    Result := 0;
  end;

begin
  if ACols < 1 then ACols := 1;
  if ARows < 1 then ARows := 1;
  if (ACols = FCols) and (ARows = FRows) then Exit;

  // Alternate screen resize: TUI apps (vim, nano) manage their own screen cells.
  if FAltScreen then
  begin
    SetLength(newLines, ARows);
    SetLength(newWrapped, ARows);
    for i := 0 to ARows - 1 do
    begin
      SetLength(newLines[i], ACols);
      newWrapped[i] := False;
      if i < Length(FLines) then
      begin
        chunkLen := Min(ACols, Length(FLines[i]));
        if chunkLen > 0 then
          Move(FLines[i][0], newLines[i][0], chunkLen * SizeOf(TTermCell));
      end;
    end;
    FLines := newLines;
    FLinesWrapped := newWrapped;
    FCols := ACols;
    FRows := ARows;
    if FCursorX >= FCols then FCursorX := FCols - 1;
    if FCursorY >= FRows then FCursorY := FRows - 1;
    FScrollTop := 0;
    FScrollBottom := FRows - 1;
    ResetTabStops();
    FChanged := True;
    Exit;
  end;

  // Absolute cursor position in the buffer:
  absCursorX := FCursorX;
  absCursorY := VisibleTop() + FCursorY;
  if absCursorY < 0 then absCursorY := 0;
  if absCursorY >= Length(FLines) then absCursorY := Length(FLines) - 1;

  paraStart := absCursorY;
  while (paraStart > 0) and (paraStart - 1 < Length(FLinesWrapped)) and FLinesWrapped[paraStart - 1] do
    Dec(paraStart);

  paraEnd := absCursorY;
  while (paraEnd < Length(FLines) - 1) and (paraEnd < Length(FLinesWrapped)) and FLinesWrapped[paraEnd] do
    Inc(paraEnd);

  cursorParaStart := paraStart;

  // With a live shell the whole visible screen is left untouched (only cell
  // widths are clamped). GNU Readline redraws its own line on SIGWINCH using
  // cursor-up movements based on the row count it last printed; reflowing any
  // row on screen would change that row count underneath it and desync the
  // cursor. Only scrollback above the viewport is reflowed.
  if not AReflowScreen then
  begin
    // If the active line starts above the viewport (very narrow/short grid),
    // preserve from its start as well so its row count stays stable.
    paraStart := Min(VisibleTop(), cursorParaStart);
    paraEnd := Length(FLines) - 1;
  end;

  newCursorLine := -1;
  newCursorCol := -1;

  // Width reflow:
  if ACols <> FCols then
  begin
    SetLength(newLines, 0);
    SetLength(newWrapped, 0);
    idx := 0;
    while idx < Length(FLines) do
    begin
      // With a live shell the whole visible screen is preserved without
      // reflow so GNU Readline's SIGWINCH cursor-up escape sequences match the
      // row offsets it last printed.
      if (not AReflowScreen) and (idx = paraStart) then
      begin
        for k := paraStart to paraEnd do
        begin
          totalNew := Length(newLines);
          SetLength(newLines, totalNew + 1);
          SetLength(newWrapped, totalNew + 1);

          // Rows above the prompt keep their full cell content when the grid
          // narrows. They are off the shell's radar, so when they later scroll
          // into history they can be reflowed without losing their tail.
          cellWidth := ACols;
          if (not AReflowScreen) and (k < cursorParaStart) then
            cellWidth := Max(ACols, Length(FLines[k]));

          SetLength(newLines[totalNew], cellWidth);
          chunkLen := Min(cellWidth, Length(FLines[k]));
          if chunkLen > 0 then
            Move(FLines[k][0], newLines[totalNew][0], chunkLen * SizeOf(TTermCell));

          newWrapped[totalNew] := FLinesWrapped[k];
          if k = absCursorY then
          begin
            newCursorLine := totalNew;
            newCursorCol := Min(ACols - 1, absCursorX);
          end;
        end;
        idx := paraEnd + 1;
        Continue;
      end;

      SetLength(logicalCells, 0);
      cursorCharOffset := -1;
      cursorFound := False;
      logicalPhysicalLines := 0;
      firstNewChunk := Length(newLines);

      while idx < Length(FLines) do
      begin
        if (not AReflowScreen) and (idx >= paraStart) then
          Break;
        Inc(logicalPhysicalLines);
        if idx = absCursorY then
        begin
          cursorCharOffset := Length(logicalCells) + absCursorX;
          cursorFound := True;
        end;

        if (idx < Length(FLines) - 1) and (idx < Length(FLinesWrapped)) and FLinesWrapped[idx] then
        begin
          cellCount := Length(FLines[idx]);
        end
        else
        begin
          cellCount := LineContentLen(FLines[idx]);
        end;

        currentCellOffset := Length(logicalCells);
        if cellCount > 0 then
        begin
          SetLength(logicalCells, currentCellOffset + cellCount);
          Move(FLines[idx][0], logicalCells[currentCellOffset], cellCount * SizeOf(TTermCell));
        end;

        if (idx < Length(FLines) - 1) and (idx < Length(FLinesWrapped)) and FLinesWrapped[idx] then
          Inc(idx)
        else
        begin
          Inc(idx);
          Break;
        end;
      end;

      if Length(logicalCells) = 0 then
        neededChunks := 1
      else
        neededChunks := (Length(logicalCells) + ACols - 1) div ACols;

      if cursorFound then
      begin
        cursorRelChunk := cursorCharOffset div ACols;
        cursorRelCol := cursorCharOffset mod ACols;
      end
      else
      begin
        cursorRelChunk := -1;
        cursorRelCol := 0;
      end;

      if cursorFound and (cursorRelChunk >= neededChunks) then
        totalChunks := cursorRelChunk + 1
      else
        totalChunks := neededChunks;

      for chunkIdx := 0 to totalChunks - 1 do
      begin
        chunkStart := chunkIdx * ACols;
        if chunkStart < Length(logicalCells) then
          chunkLen := Min(ACols, Length(logicalCells) - chunkStart)
        else
          chunkLen := 0;

        totalNew := Length(newLines);
        SetLength(newLines, totalNew + 1);
        SetLength(newWrapped, totalNew + 1);
        SetLength(newLines[totalNew], ACols);
        if chunkLen > 0 then
          Move(logicalCells[chunkStart], newLines[totalNew][0], chunkLen * SizeOf(TTermCell));

        if chunkIdx < totalChunks - 1 then
          newWrapped[totalNew] := True
        else
          newWrapped[totalNew] := False;

        if cursorFound and (newCursorLine < 0) and (chunkIdx = cursorRelChunk) then
        begin
          newCursorLine := totalNew;
          newCursorCol := cursorRelCol;
        end;
      end;
    end;

    FLines := newLines;
    FLinesWrapped := newWrapped;
    if newCursorLine < 0 then
    begin
      newCursorLine := Length(FLines) - 1;
      newCursorCol := 0;
    end;
  end
  else
  begin
    newCursorLine := absCursorY;
    newCursorCol := absCursorX;
  end;

  // Height adjustment on FLines:
  bufTotalLines := Length(FLines);
  if newCursorLine < 0 then newCursorLine := 0;
  if newCursorLine >= bufTotalLines then newCursorLine := bufTotalLines - 1;

  if bufTotalLines < ARows then
  begin
    SetLength(FLines, ARows);
    SetLength(FLinesWrapped, ARows);
    for i := bufTotalLines to ARows - 1 do
    begin
      SetLength(FLines[i], ACols);
      FLinesWrapped[i] := False;
    end;
    FCursorY := newCursorLine;
  end
  else
  begin
    availAfter := (bufTotalLines - 1) - newCursorLine;
    if availAfter > 0 then
    begin
      maxTrim := bufTotalLines - Max(ARows, newCursorLine + 1);
      trimCount := Min(availAfter, maxTrim);
      while (trimCount > 0) and (LineContentLen(FLines[bufTotalLines - 1]) = 0) do
      begin
        Dec(trimCount);
        Dec(bufTotalLines);
      end;
      SetLength(FLines, bufTotalLines);
      SetLength(FLinesWrapped, bufTotalLines);
    end;

    FCursorY := newCursorLine - (bufTotalLines - ARows);
    if FCursorY < 0 then
      FCursorY := 0
    else if FCursorY >= ARows then
      FCursorY := ARows - 1;
  end;

  FCursorX := Min(ACols - 1, Max(0, newCursorCol));
  FCols := ACols;
  FRows := ARows;
  FScrollTop := 0;
  FScrollBottom := FRows - 1;
  FViewOffset := 0;
  FWrapPending := False;
  ResetTabStops();
  FChanged := True;
end;

function TTerminalEmulator.ViewCell(AViewRow, ACol: Int32): TTermCell;
var
  idx: Int32;
begin
  FillByte(Result, SizeOf(Result), 0);
  Result.Attr.FG.Kind := tckDefault;
  Result.Attr.BG.Kind := tckDefault;
  idx := VisibleTop() - FViewOffset + AViewRow;
  if (idx < 0) or (idx >= Length(FLines)) then Exit;
  if (ACol < 0) or (ACol >= Length(FLines[idx])) then Exit;
  Result := FLines[idx][ACol];
end;

function TTerminalEmulator.GetMouseTracking(): Boolean;
begin
  Result := FMouseMode <> tmmNone;
end;

static function TTerminalEmulator.IsRtlCodePoint(ACode: UInt32): Boolean;
begin
  Result :=
    ((ACode >= $0590) and (ACode <= $05FF)) or   // Hebrew
    ((ACode >= $0600) and (ACode <= $06FF)) or   // Arabic
    ((ACode >= $0700) and (ACode <= $074F)) or   // Syriac
    ((ACode >= $0750) and (ACode <= $077F)) or   // Arabic Supplement
    ((ACode >= $0780) and (ACode <= $07BF)) or   // Thaana
    ((ACode >= $07C0) and (ACode <= $08FF)) or   // NKo, Samaritan, Arabic Ext-A
    ((ACode >= $FB1D) and (ACode <= $FDFF)) or   // Hebrew/Arabic presentation A
    ((ACode >= $FE70) and (ACode <= $FEFF));     // Arabic presentation B
end;

function TTerminalEmulator.CellText(const ACell: TTermCell): string;
var
  i: Int32;

  function ToUtf8(ACode: UInt32): string;
  begin
    if ACode < $80 then
    begin
      SetLength(Result, 1);
      Result[0] := Byte(ACode);
    end
    else if ACode < $800 then
    begin
      SetLength(Result, 2);
      Result[0] := Byte($C0 or (ACode shr 6));
      Result[1] := Byte($80 or (ACode and $3F));
    end
    else if ACode < $10000 then
    begin
      SetLength(Result, 3);
      Result[0] := Byte($E0 or (ACode shr 12));
      Result[1] := Byte($80 or ((ACode shr 6) and $3F));
      Result[2] := Byte($80 or (ACode and $3F));
    end
    else
    begin
      SetLength(Result, 4);
      Result[0] := Byte($F0 or (ACode shr 18));
      Result[1] := Byte($80 or ((ACode shr 12) and $3F));
      Result[2] := Byte($80 or ((ACode shr 6) and $3F));
      Result[3] := Byte($80 or (ACode and $3F));
    end;
  end;

begin
  if ACell.Code = 0 then
    Exit(' ');

  Result := ToUtf8(ACell.Code);
  for i := 0 to ACell.CombCount - 1 do
    Result := Result + ToUtf8(ACell.Comb[i]);
end;

function TTerminalEmulator.ViewLineText(AViewRow: Int32; ATrimRight: Boolean): string;
var
  c: Int32;
  cell: TTermCell;
  lastNonSpace: Int32;
begin
  Result := '';
  lastNonSpace := 0;
  for c := 0 to FCols - 1 do
  begin
    cell := ViewCell(AViewRow, c);
    if cfWideTail in cell.Flags then
      Continue;
    Result := Result + CellText(cell);
    // Track a byte offset into Result, not a column: wide and multi-byte
    // characters make the two differ.
    if (cell.Code <> 0) and (cell.Code <> 32) then
      lastNonSpace := Length(Result);
  end;
  if ATrimRight then
  begin
    SetLength(Result, lastNonSpace);
    while (Length(Result) > 0) and (Result[Length(Result) - 1] = Ord(' ')) do
      SetLength(Result, Length(Result) - 1);
  end;
end;

function TTerminalEmulator.SelectedText(ALine1, ACol1, ALine2, ACol2: Int32): string;
var
  y, c, tmp: Int32;
  lineText: string;
  aLine, aCol: Int32;
begin
  Result := '';
  if ALine1 > ALine2 then
  begin
    tmp := ALine1; ALine1 := ALine2; ALine2 := tmp;
    tmp := ACol1; ACol1 := ACol2; ACol2 := tmp;
  end;
  for y := ALine1 to ALine2 do
  begin
    aLine := y;
    if y = ALine1 then
      aCol := ACol1
    else
      aCol := 0;
    lineText := '';
    for c := aCol to FCols - 1 do
    begin
      if (y = ALine2) and (c > ACol2) then
        Break;
      if cfWideTail in ViewCell(aLine, c).Flags then
        Continue;
      lineText := lineText + CellText(ViewCell(aLine, c));
    end;
    while (Length(lineText) > 0) and (lineText[Length(lineText) - 1] = Ord(' ')) do
      SetLength(lineText, Length(lineText) - 1);
    Result := Result + lineText;
    if y < ALine2 then
      Result := Result + LineEnding;
  end;
end;

function TTerminalEmulator.HistoryCount(): Int32;
begin
  if FAltScreen then Exit(0);
  Result := Length(FLines) - FRows;
  if Result < 0 then Result := 0;
end;

function TTerminalEmulator.TotalLines(): Int32;
begin
  Result := Length(FLines);
end;

function TTerminalEmulator.ScrollOffset(): Int32;
begin
  Result := FViewOffset;
end;

procedure TTerminalEmulator.ScrollView(ADelta: Int32);
var
  maxOff: Int32;
begin
  if FAltScreen then Exit;
  maxOff := Length(FLines) - FRows;
  if maxOff < 0 then maxOff := 0;
  Inc(FViewOffset, ADelta);
  if FViewOffset < 0 then FViewOffset := 0;
  if FViewOffset > maxOff then FViewOffset := maxOff;
  FChanged := True;
end;

procedure TTerminalEmulator.SetScrollOffset(AOffset: Int32);
var
  maxOff: Int32;
begin
  if FAltScreen then Exit;
  maxOff := HistoryCount();
  if AOffset < 0 then AOffset := 0;
  if AOffset > maxOff then AOffset := maxOff;
  if FViewOffset <> AOffset then
  begin
    FViewOffset := AOffset;
    FChanged := True;
  end;
end;

procedure TTerminalEmulator.ScrollToBottom();
begin
  if FViewOffset <> 0 then
  begin
    FViewOffset := 0;
    FChanged := True;
  end;
end;

function TTerminalEmulator.TakeResponse(): string;
begin
  Result := FResponse;
  FResponse := '';
end;

function TTerminalEmulator.TakeBell(): Boolean;
begin
  Result := FBell;
  FBell := False;
end;

function TTerminalEmulator.TakeChanged(): Boolean;
begin
  Result := FChanged;
  FChanged := False;
end;

end.
