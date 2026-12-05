// Test-only bridge injected by `SelfTest.installTestBridge` during `--script`
// runs. Kept out of `lister.d.ts` so user scripts never see it.
declare namespace ListerTestBridge {
  type PaneSide = "left" | "right" | "active";

  interface NavLockState {
    readonly enabled: boolean;
    readonly desynced: boolean;
  }

  interface PaneState {
    readonly checkboxMode: boolean;
    readonly checkedCount: number;
    readonly viewMode: string;
  }

  interface CheckboxCellState {
    readonly visible: boolean;
    readonly checked: boolean;
  }

  interface CheckboxProbeResult {
    readonly checked: boolean;
    readonly fired: boolean;
  }

  interface TestBridge {
    waitIdle(maxSeconds?: number): void;
    tempDir(prefix?: string): string;
    removeDir(path: string): boolean;
    click(label: string): string;
    navLock(): NavLockState;
    paneState(side?: PaneSide): PaneState;
    checkboxCell(row: number, side?: PaneSide): CheckboxCellState;
    selectRows(rows: number[], side?: PaneSide): void;
    action(name: string, side?: PaneSide): boolean;
    setPref(key: string, value: unknown): boolean;
    probeCheckboxButton(): CheckboxProbeResult;
  }
}

declare const __test: ListerTestBridge.TestBridge;
