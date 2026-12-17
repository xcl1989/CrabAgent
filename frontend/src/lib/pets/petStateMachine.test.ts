import { describe, expect, it } from "vitest";
import { derivePetState, toolAnimation } from "./petStateMachine";

describe("toolAnimation", () => {
  it("maps ACP kind:title payloads to expressive animations", () => {
    expect(toolAnimation("execute:DEVELOPER_DIR=/Applications/Xcode.app xcodebuild build")).toBe("tool-using");
    expect(toolAnimation("read:/Users/demo/App.swift")).toBe("reading");
    expect(toolAnimation("edit:/Users/demo/App.swift")).toBe("typing");
    expect(toolAnimation("search:iOS 27.3")).toBe("searching");
    expect(toolAnimation("fetch:https://example.com")).toBe("searching");
    expect(toolAnimation("think:planning")).toBe("thinking");
  });

  it("maps normalized ACP kinds and built-in tools", () => {
    expect(toolAnimation("execute")).toBe("tool-using");
    expect(toolAnimation("office_batch_edit")).toBe("typing");
    expect(toolAnimation("office_read")).toBe("reading");
    expect(toolAnimation("macos_click")).toBe("tool-using");
    expect(toolAnimation("browser_open")).toBe("searching");
  });

  it("drives derivePetState with ACP tool names", () => {
    const state = derivePetState({
      status: "working",
      message: "正在执行命令",
      toolName: "execute",
    });
    expect(state.animation).toBe("tool-using");
    expect(state.detail).toBe("正在执行命令");
  });
});
