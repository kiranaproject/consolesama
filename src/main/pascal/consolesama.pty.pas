// consolesama.pty.pas — pseudo terminal (PTY) session management
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit ConsoleSama.Pty;

interface

uses
  Classes, SysUtils, Floria.DynLib;

type
  // TTerminalPTY — one shell process attached to one PTY master
  TTerminalPTY = class
  private
    FMaster: Int32;
    FSlaveName: string;
    FChildPid: cint;
    FExited: Boolean;
    FExitStatus: Int32;
    FCols: Int32;
    FRows: Int32;
    FLastError: string;
    procedure SetWinsize(ACols, ARows: Int32);
    function  Spawn(const AShell: string; ACwd: string): Boolean;
  public
    constructor Create(ACols, ARows: Int32; const AShell: string = ''; ACwd: string = '');
    destructor Destroy(); override;

    // Read pending output: >0 bytes, 0 nothing available, -1 EOF / child closed.
    function  ReadOutput(ABuffer: PByte; AMaxBytes: Int32): Int32;
    // Write keyboard input to the shell.
    function  WriteInput(const AData: string): Int32;
    procedure Resize(ACols, ARows: Int32);
    function  PollAlive(): Boolean;
    procedure Terminate();

    property MasterFd: Int32 read FMaster;
    property SlaveName: string read FSlaveName;
    property ChildPid: cint read FChildPid;
    property Cols: Int32 read FCols;
    property Rows: Int32 read FRows;
    property Exited: Boolean read FExited;
    property ExitStatus: Int32 read FExitStatus;
    property LastError: string read FLastError;
  end;

implementation

const
  O_RDWR     = 2;
  O_NOCTTY   = $100;
  O_NONBLOCK = $800;
  TIOCSCTTY  = $540E;
  TIOCSWINSZ = $5414;
  SIG_HUP    = 1;
  SIG_KILL   = 9;
  WNOHANG    = 1;
  F_SETFL    = 4;
  ESYS_EAGAIN = 11;

type
  TWinsize = record
    ws_row: UInt16;
    ws_col: UInt16;
    ws_xpixel: UInt16;
    ws_ypixel: UInt16;
  end;

function posix_openpt(flags: cint): cint; cdecl; external 'c';
function grantpt(fd: cint): cint; cdecl; external 'c';
function unlockpt(fd: cint): cint; cdecl; external 'c';
function ptsname_r(fd: cint; buf: PChar; buflen: csize_t): cint; cdecl; external 'c';
function ioctl(fd: cint; request: culong; arg: Pointer): cint; cdecl; external 'c';
function execvp(file_: PChar; argv: PPChar): cint; cdecl; external 'c';
function setsid(): cint; cdecl; external 'c';
function setenv(name, value: PChar; overwrite: cint): cint; cdecl; external 'c';
function fcntl(fd: cint; cmd: cint; arg: cint): cint; cdecl; external 'c';
function c_fork(): cint; cdecl; external 'c' name 'fork';
function c_open(path: PChar; flags: cint): cint; cdecl; external 'c' name 'open';
function c_close(fd: cint): cint; cdecl; external 'c' name 'close';
function c_dup2(oldfd, newfd: cint): cint; cdecl; external 'c' name 'dup2';
function c_read(fd: cint; buf: Pointer; count: csize_t): cssize_t; cdecl; external 'c' name 'read';
function c_write(fd: cint; buf: Pointer; count: csize_t): cssize_t; cdecl; external 'c' name 'write';
function c_chdir(path: PChar): cint; cdecl; external 'c' name 'chdir';
function c_waitpid(pid: cint; status: Pcint; options: cint): cint; cdecl; external 'c' name 'waitpid';
function c_kill(pid: cint; sig: cint): cint; cdecl; external 'c' name 'kill';
function c_errno_ptr(): Pcint; cdecl; external 'c' name '__errno_location';
procedure c_exit(status: cint); cdecl; external 'c' name '_exit';

constructor TTerminalPTY.Create(ACols, ARows: Int32; const AShell: string;
  ACwd: string);
var
  shell: string;
begin
  inherited Create();
  FMaster := -1;
  FChildPid := 0;
  FExited := False;
  FExitStatus := 0;
  FCols := ACols;
  FRows := ARows;
  FSlaveName := '';

  shell := AShell;
  if shell = '' then
    shell := GetEnvironmentVariable('SHELL');
  if (shell = '') or (not FileExists(shell)) then
  begin
    if FileExists('/bin/bash') then
      shell := '/bin/bash'
    else
      shell := '/bin/sh';
  end;

  if not Spawn(shell, ACwd) then
    WriteLn(StdErr, '[pty] failed to spawn ', shell, ': ', FLastError);
end;

destructor TTerminalPTY.Destroy();
begin
  Terminate();
  inherited Destroy();
end;

function TTerminalPTY.Spawn(const AShell: string; ACwd: string): Boolean;
var
  master: cint;
  nameBuf: array[0..255] of Byte;
  argv: array[0..1] of PChar;
  pid: cint;
  slaveFd, fd: cint;
begin
  Result := False;
  master := posix_openpt(O_RDWR or O_NOCTTY);
  if master < 0 then
  begin
    FLastError := 'posix_openpt failed';
    Exit;
  end;

  if (grantpt(master) <> 0) or (unlockpt(master) <> 0) then
  begin
    FLastError := 'grantpt/unlockpt failed';
    c_close(master);
    Exit;
  end;

  FillByte(nameBuf, SizeOf(nameBuf), 0);
  if ptsname_r(master, PChar(@nameBuf[0]), SizeOf(nameBuf)) <> 0 then
  begin
    FLastError := 'ptsname_r failed';
    c_close(master);
    Exit;
  end;
  FSlaveName := string(PChar(@nameBuf[0]));

  // Non-blocking master so the UI thread never stalls on an idle shell.
  fcntl(master, F_SETFL, O_NONBLOCK);

  pid := c_fork();
  if pid < 0 then
  begin
    FLastError := 'fork failed';
    c_close(master);
    Exit;
  end;

  if pid = 0 then
  begin
    // Child: detach, attach the slave as controlling terminal, exec shell.
    setsid();
    slaveFd := c_open(PChar(FSlaveName), O_RDWR);
    if slaveFd < 0 then
      c_exit(1);
    ioctl(slaveFd, TIOCSCTTY, nil);
    c_dup2(slaveFd, 0);
    c_dup2(slaveFd, 1);
    c_dup2(slaveFd, 2);
    for fd := 3 to 255 do
      c_close(fd);

    setenv(PChar('TERM'), PChar('xterm-256color'), 1);
    setenv(PChar('COLORTERM'), PChar('truecolor'), 1);
    setenv(PChar('SHELL'), PChar(AShell), 1);
    if ACwd <> '' then
      c_chdir(PChar(ACwd));

    argv[0] := PChar(AShell);
    argv[1] := nil;
    execvp(PChar(AShell), @argv[0]);
    c_exit(127);
  end;

  // Parent process
  FMaster := master;
  FChildPid := pid;
  SetWinsize(FCols, FRows);
  Result := True;
end;

procedure TTerminalPTY.SetWinsize(ACols, ARows: Int32);
var
  ws: TWinsize;
begin
  if FMaster < 0 then Exit;
  if ACols < 1 then ACols := 1;
  if ARows < 1 then ARows := 1;
  ws.ws_col := UInt16(ACols);
  ws.ws_row := UInt16(ARows);
  ws.ws_xpixel := 0;
  ws.ws_ypixel := 0;
  ioctl(FMaster, TIOCSWINSZ, @ws);
end;

function TTerminalPTY.ReadOutput(ABuffer: PByte; AMaxBytes: Int32): Int32;
var
  n: cssize_t;
  err: cint;
begin
  Result := 0;
  if (FMaster < 0) or FExited then Exit;
  n := c_read(FMaster, ABuffer, csize_t(AMaxBytes));
  if n > 0 then
    Result := Int32(n)
  else if n = 0 then
    Result := -1
  else
  begin
    err := c_errno_ptr()^;
    if err = ESYS_EAGAIN then
      Result := 0
    else
      Result := -1;
  end;
end;

function TTerminalPTY.WriteInput(const AData: string): Int32;
var
  total, n, remaining: cssize_t;
  p: PByte;
begin
  Result := -1;
  if FMaster < 0 then Exit;
  if AData = '' then Exit(0);

  total := 0;
  p := PByte(PChar(AData));
  remaining := Length(AData);
  while remaining > 0 do
  begin
    n := c_write(FMaster, p, csize_t(remaining));
    if n < 0 then
    begin
      if c_errno_ptr()^ = ESYS_EAGAIN then
        Continue
      else
        Exit(-1);
    end;
    Inc(total, n);
    p := p + n;
    Dec(remaining, n);
  end;
  Result := Int32(total);
end;

procedure TTerminalPTY.Resize(ACols, ARows: Int32);
begin
  if (ACols = FCols) and (ARows = FRows) then Exit;
  FCols := ACols;
  FRows := ARows;
  SetWinsize(ACols, ARows);
end;

function TTerminalPTY.PollAlive(): Boolean;
var
  status: cint;
  r: cint;
begin
  Result := False;
  if FExited or (FChildPid <= 0) then Exit;
  status := 0;
  r := c_waitpid(FChildPid, @status, WNOHANG);
  if r = FChildPid then
  begin
    FExited := True;
    FExitStatus := status;
    Exit(False);
  end;
  Result := True;
end;

procedure TTerminalPTY.Terminate();
begin
  if FMaster >= 0 then
  begin
    if (FChildPid > 0) and not FExited then
    begin
      c_kill(FChildPid, SIG_HUP);
      c_kill(FChildPid, SIG_KILL);
    end;
    c_close(FMaster);
    FMaster := -1;
  end;
  if (FChildPid > 0) and not FExited then
    FExited := True;
end;

end.
