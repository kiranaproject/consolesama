// TestRunner.pas — console test runner for consolesama
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

program TestRunner;

uses
  SysUtils, blaise.testing, blaise.testing.runner.text,
  ConsoleSama.Vt.Test,
  ConsoleSama.Keys.Test,
  ConsoleSama.Pty.Test,
  ConsoleSama.Window.Test;

begin
  Halt(RunAll());
end.
