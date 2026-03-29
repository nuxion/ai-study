# Tool Execution in Agent Libraries — Deep Dive

## 1. smolagents Loop Analysis

### ToolCallingAgent — One Full Iteration

The `ToolCallingAgent` relies on the **provider's native tool calling API**. Here is one full iteration through `_step_stream()` (`agents.py:1276`):

1. **Memory → Messages**: `write_memory_to_messages()` serializes the full conversation history (system prompt, task, prior action steps with observations) into a list of `ChatMessage` dicts.

2. **LLM Call**: `model.generate()` is called with `tools_to_call_from=self.tools_and_managed_agents` (`agents.py:1309-1313`). Inside the `Model` base class, `_prepare_completion_kwargs()` (`models.py:502`) converts each tool to an OpenAI-compatible JSON schema via `get_tool_json_schema()` (`models.py:288`) and passes them as the `tools` parameter. The provider handles structured tool call parsing natively.

3. **Fallback Parsing**: If the model response has no `tool_calls` (e.g., the provider didn't parse them), smolagents falls back to `model.parse_tool_calls()` (`agents.py:1328-1331`). This method extracts a JSON blob from the text response using `get_tool_call_from_text()` (`models.py:400`) — a regex/JSON parser that looks for `{"name": ..., "arguments": ...}` in the output.

4. **Tool Execution**: `process_tool_calls()` (`agents.py:1361`) iterates over the parsed `ToolCall` objects. For a single call, it executes directly; for multiple calls, it uses `ThreadPoolExecutor` for parallel execution (`agents.py:1426-1434`). Each call goes through `execute_tool_call()` (`agents.py:1453`) which:
   - Looks up the tool in `self.tools` or `self.managed_agents`
   - Substitutes state variables in arguments
   - Validates arguments via `validate_tool_arguments()`
   - Calls `tool(**arguments, sanitize_inputs_outputs=True)`

5. **Observation Recording**: Results are stringified and stored in `memory_step.observations`. The step is appended to `self.memory.steps`.

6. **Final Answer Check**: If any tool call targets `"final_answer"`, the loop terminates and returns that output.

### CodeAgent — One Full Iteration

The `CodeAgent` bypasses provider tool calling entirely. Here is one full iteration through `_step_stream()` (`agents.py:1639`):

1. **Memory → Messages**: Same as ToolCallingAgent.

2. **LLM Call**: `model.generate()` is called **without** `tools_to_call_from` — no tool schemas are sent. Instead, tool descriptions are injected into the **system prompt** via `to_code_prompt()` (`tools.py:258`), rendering each tool as a Python function signature with docstring. The model is prompted to output Python code between `<code>` / `</code>` tags (or markdown fences). Optionally, structured output mode (`CODEAGENT_RESPONSE_FORMAT`, `models.py:43`) forces a JSON response with `{"thought": ..., "code": ...}`.

3. **Code Parsing**: `parse_code_blobs()` extracts Python code from between the code block tags (`agents.py:1709`). No provider-level tool call parsing is involved.

4. **Code Execution**: The parsed code string is sent to `self.python_executor(code_action)` (`agents.py:1727`). The executor (`LocalPythonExecutor` or remote: Docker, E2B, Modal, Wasm, Blaxel) runs the code in a sandboxed environment. Tools are injected into the executor's namespace via `send_tools()`, so the LLM's code can call `search_web(query="...")` directly as a Python function.

5. **Observation Recording**: Execution logs and the final output are captured as `memory_step.observations`.

6. **Final Answer Check**: If the code calls `final_answer(...)`, the executor sets `is_final_answer=True`.

### Key Differences

| Aspect | ToolCallingAgent | CodeAgent |
|---|---|---|
| Tool schema delivery | Provider API `tools` param | System prompt (Python signatures) |
| Action format | JSON tool calls | Python code |
| Parsing | Provider-native + JSON fallback | Regex code block extraction |
| Execution | Direct function call per tool | Sandboxed Python interpreter |
| Parallel tool calls | Via ThreadPoolExecutor | Via Python code (loops, etc.) |
| Composability | One tool per call (or parallel) | Arbitrary code: loops, conditionals, nesting |
| Provider dependency | Requires tool calling support | Works with any text-generating model |
| Safety | Arguments validated per-tool | Requires sandboxed executor |

---

## 2. Provider-Native vs Library-Managed Tool Calling

### Comparison Table

| Criterion | Provider-Native (A) | Library-Managed (B) |
|---|---|---|
| **Reliability** | High — provider handles parsing, returns structured objects. Rare failures. | Medium — depends on prompt adherence. Malformed JSON/code requires retry. smolagents uses `parse_tool_calls()` as fallback (`models.py:583`). |
| **Portability** | Medium — tied to providers that support `tools` param (OpenAI, Anthropic, Google, etc.). Not available for all models. | High — works with any model that generates text. Only requires prompt engineering. |
| **Flexibility** | Low-Medium — constrained to flat tool calls. Some providers support parallel calls. No nesting, no conditionals across calls. | High — CodeAgent can write loops, conditionals, compose multiple tools in one step. Dramatically reduces round-trips for complex tasks. |
| **Latency & Cost** | Lower per step — one call returns structured tool use. But complex tasks need many round-trips (one per tool call). | Potentially lower total — one code block can invoke multiple tools, reducing LLM round-trips. But code generation may use more output tokens. |
| **Schema handling** | Schemas sent as structured JSON alongside the request. Provider optimizes for them (constrained decoding, fine-tuning). | Schemas embedded in system prompt as text. Uses more prompt tokens. Model must "understand" the signatures. |
| **Error recovery** | Provider returns parse errors or the model self-corrects. Pydantic-AI adds `RetryPromptPart` with validation errors. | Library must catch parse/execution errors and feed them back as observations. smolagents raises `AgentParsingError` / `AgentExecutionError` which the loop catches and retries. |

### Prose Analysis

**Provider-native** is the dominant approach: pydantic-ai and mirascope use it exclusively, and smolagents' `ToolCallingAgent` uses it as primary with a JSON-text fallback. The main advantage is reliability — providers like OpenAI and Anthropic have fine-tuned their models specifically for tool calling, and some use constrained decoding to guarantee valid JSON. This eliminates an entire class of parsing bugs.

**Library-managed** (exemplified by smolagents' `CodeAgent`) trades reliability for flexibility. The key insight is that tool calling via code eliminates the "one action per step" bottleneck. A CodeAgent can write:
```python
results = [search_web(q) for q in queries]
combined = "\n".join(results)
final_answer(summarize(combined))
```
This replaces 3+ round-trips with a single step. HuggingFace's benchmarks show CodeAgent outperforming ToolCallingAgent on complex tasks for this reason.

The **hybrid approach** smolagents uses is instructive: `ToolCallingAgent._step_stream()` first checks if the provider returned structured `tool_calls`. If not, it falls back to `parse_tool_calls()` which extracts JSON from text (`agents.py:1327-1334`). This means the same agent works with providers that do and don't support native tool calling.

### How Other Libraries Handle This

- **Pydantic-AI**: Exclusively provider-native. Tools defined via `@agent.tool` / `@agent.tool_plain` are converted to JSON schemas and sent through the provider API. No fallback parsing. Validation errors trigger automatic retry via `RetryPromptPart`. Supports multiple providers (12+) but all must have native tool calling.

- **Mirascope**: Exclusively provider-native. The `@llm.tool` decorator + provider string format (`"openai/gpt-4o"`) handles schema conversion per-provider. The user-written loop calls `response.execute_tools()` then `response.resume(tool_outputs)`. No abstraction layer for custom parsing — if the provider doesn't support tool calling, you can't use tools.

Neither pydantic-ai nor mirascope offers a code-as-action mode. This is smolagents' unique differentiator.

---

## 3. Implications for Our Library Design

### Should `LLMProvider` require native tool calling?

**Recommendation: Provider-native as primary, with an optional text-parsing fallback.**

The `LLMProvider` protocol from AGENT.md should:
1. Accept `tools: list[dict]` in the `chat()` method (as already designed)
2. Return `LLMResponse.tool_calls` when the provider supports it natively
3. Provide a `parse_tool_calls(response: LLMResponse) -> LLMResponse` method (like smolagents' `Model.parse_tool_calls`) that extracts tool calls from text content when `tool_calls` is None

This keeps the default path clean while supporting models without native tool calling (local models, older APIs).

```python
class LLMProvider(Protocol):
    def chat(
        self,
        messages: list[dict],
        tools: list[dict] | None = None,
        **kwargs: Any,
    ) -> LLMResponse: ...

    def parse_tool_calls(self, response: LLMResponse) -> LLMResponse:
        """Fallback: extract tool calls from text content. Default impl parses JSON."""
        ...
```

### Is a CodeAgent-style mode worth supporting?

**Recommendation: Not in v1, but design for it.**

Code-as-action is powerful but requires:
- A sandboxed Python executor (significant complexity — smolagents supports 6 executor backends)
- Security hardening (import restrictions, timeouts, resource limits)
- Different prompt engineering (tool signatures in system prompt vs API schema)

For v1, the overhead doesn't justify the benefit. However, the design should not preclude it:
- The `Tool.to_code_prompt()` pattern (tool as Python signature string) is cheap to add
- Keep the `Agent.step()` method modular so a `CodeAgent` subclass can override it
- The `PythonExecutor` can be a separate package/plugin

**When it makes sense**: Research agents, data analysis tasks, or any scenario where the agent needs to compose multiple tools in a single reasoning step.

### How should `Tool` and `ToolRegistry` change?

Minimal changes needed:

1. **Add `to_code_prompt()` to `Tool`** — Returns a Python function signature + docstring representation. This is orthogonal to the JSON schema and costs almost nothing to implement. smolagents does this at `tools.py:258`.

2. **Add a default `parse_tool_calls()` to `LLMProvider`** — A simple JSON extractor (look for `{"name": ..., "arguments": ...}` in text). This is the fallback for providers without native tool calling.

3. **Keep `ToolRegistry.schemas()` as-is** — It already generates OpenAI-compatible tool schemas. No change needed for the provider-native path.

```python
class Tool(Protocol):
    name: str
    description: str
    parameters: dict[str, Any]

    def execute(self, **kwargs: Any) -> str: ...

    def to_code_prompt(self) -> str:
        """Return a Python function signature representation for code-as-action mode."""
        args = ", ".join(f"{k}: {v.get('type', 'Any')}" for k, v in self.parameters.items())
        return f'def {self.name}({args}) -> str:\n    """{self.description}"""'
```

---

## 4. Built-in Tool Design: `PythonInterpreter`

A Python code execution tool — the most universally useful built-in, and the one smolagents uses as its core CodeAgent mechanism (`default_tools.py:39`).

### Implementation

```python
"""Built-in PythonInterpreter tool for the agent library."""

import ast
import io
import contextlib
import signal
import textwrap
from dataclasses import dataclass, field
from typing import Any


@dataclass
class ExecutionResult:
    """Result of a Python code execution."""
    output: str
    stdout: str
    success: bool
    error: str | None = None


class PythonInterpreter:
    """
    A sandboxed Python code execution tool.

    Executes Python code snippets in a restricted environment with:
    - Import whitelist enforcement
    - Execution timeout
    - Captured stdout/stderr
    - Persistent state across calls (variables survive between invocations)
    """

    # --- Tool protocol fields ---
    name: str = "python_interpreter"
    description: str = (
        "Executes a Python code snippet and returns the result. "
        "Variables persist across calls within the same agent run. "
        "Use print() for intermediate output. The last expression's value is returned."
    )
    parameters: dict[str, Any] = field(default_factory=lambda: {
        "code": {
            "type": "string",
            "description": "Python code to execute. All variables from previous calls are available.",
        }
    })

    # --- Configuration ---
    allowed_imports: set[str] = field(default_factory=lambda: {
        "math", "statistics", "random", "datetime", "json", "re",
        "collections", "itertools", "functools", "operator",
        "string", "textwrap", "unicodedata",
        "fractions", "decimal",
        "hashlib", "base64",
        "copy", "dataclasses",
    })
    timeout_seconds: int = 30
    max_output_length: int = 10_000

    def __init__(
        self,
        allowed_imports: set[str] | None = None,
        timeout_seconds: int = 30,
        max_output_length: int = 10_000,
    ):
        if allowed_imports is not None:
            self.allowed_imports = allowed_imports
        self.timeout_seconds = timeout_seconds
        self.max_output_length = max_output_length
        self._state: dict[str, Any] = {}  # Persistent execution state

    def execute(self, *, code: str) -> str:
        """Execute Python code and return the result as a string."""
        result = self._run_sandboxed(code)
        if not result.success:
            return f"Error: {result.error}"

        parts = []
        if result.stdout.strip():
            parts.append(f"Stdout:\n{result.stdout.strip()}")
        if result.output:
            parts.append(f"Result: {result.output}")
        return "\n".join(parts) if parts else "Code executed successfully (no output)."

    def _run_sandboxed(self, code: str) -> ExecutionResult:
        """Run code with import validation, timeout, and output capture."""
        # 1. Validate imports
        try:
            tree = ast.parse(code)
        except SyntaxError as e:
            return ExecutionResult(output="", stdout="", success=False, error=f"SyntaxError: {e}")

        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                for alias in node.names:
                    module = alias.name.split(".")[0]
                    if module not in self.allowed_imports:
                        return ExecutionResult(
                            output="", stdout="", success=False,
                            error=f"Import not allowed: '{module}'. Allowed: {sorted(self.allowed_imports)}",
                        )
            elif isinstance(node, ast.ImportFrom):
                if node.module:
                    module = node.module.split(".")[0]
                    if module not in self.allowed_imports:
                        return ExecutionResult(
                            output="", stdout="", success=False,
                            error=f"Import not allowed: '{module}'. Allowed: {sorted(self.allowed_imports)}",
                        )

        # 2. Block dangerous builtins
        restricted_builtins = {
            "exec", "eval", "compile", "__import__",
            "open", "input", "breakpoint",
        }
        safe_builtins = {
            k: v for k, v in __builtins__.items()
            if k not in restricted_builtins
        } if isinstance(__builtins__, dict) else {
            k: getattr(__builtins__, k) for k in dir(__builtins__)
            if k not in restricted_builtins
        }

        # 3. Prepare execution: split last expression for return value
        last_expr_value = None
        if tree.body and isinstance(tree.body[-1], ast.Expr):
            last_expr = ast.Expression(body=tree.body[-1].value)
            tree.body = tree.body[:-1]
            last_expr_code = compile(ast.fix_missing_locations(last_expr), "<tool>", "eval")
        else:
            last_expr_code = None

        main_code = compile(ast.fix_missing_locations(tree), "<tool>", "exec")

        # 4. Execute with timeout and captured output
        stdout_capture = io.StringIO()
        exec_globals = {"__builtins__": safe_builtins, **self._state}

        def _timeout_handler(signum, frame):
            raise TimeoutError(f"Execution timed out after {self.timeout_seconds}s")

        old_handler = signal.signal(signal.SIGALRM, _timeout_handler)
        signal.alarm(self.timeout_seconds)
        try:
            with contextlib.redirect_stdout(stdout_capture):
                exec(main_code, exec_globals)
                if last_expr_code is not None:
                    last_expr_value = eval(last_expr_code, exec_globals)
        except TimeoutError as e:
            return ExecutionResult(output="", stdout=stdout_capture.getvalue(), success=False, error=str(e))
        except Exception as e:
            return ExecutionResult(
                output="", stdout=stdout_capture.getvalue(), success=False,
                error=f"{type(e).__name__}: {e}",
            )
        finally:
            signal.alarm(0)
            signal.signal(signal.SIGALRM, old_handler)

        # 5. Persist variables (excluding builtins and modules)
        for k, v in exec_globals.items():
            if k != "__builtins__" and not k.startswith("_"):
                self._state[k] = v

        # 6. Format output
        stdout_text = stdout_capture.getvalue()
        output_text = repr(last_expr_value) if last_expr_value is not None else ""

        # Truncate if needed
        if len(stdout_text) > self.max_output_length:
            stdout_text = stdout_text[:self.max_output_length] + "\n... (truncated)"
        if len(output_text) > self.max_output_length:
            output_text = output_text[:self.max_output_length] + "... (truncated)"

        return ExecutionResult(output=output_text, stdout=stdout_text, success=True)

    def reset(self):
        """Clear persistent state between agent runs."""
        self._state.clear()
```

### Registration with ToolRegistry

```python
from agent_lib import Agent, ToolRegistry

# Direct registration
registry = ToolRegistry()
interpreter = PythonInterpreter(timeout_seconds=15)
registry.register(interpreter)

# Or via Agent constructor
agent = Agent(
    provider=my_provider,
    tools=[PythonInterpreter()],
)
```

### Schema Generation

The `ToolRegistry.schemas()` method reads the tool's protocol fields and produces:

```json
{
  "type": "function",
  "function": {
    "name": "python_interpreter",
    "description": "Executes a Python code snippet and returns the result. Variables persist across calls within the same agent run. Use print() for intermediate output. The last expression's value is returned.",
    "parameters": {
      "type": "object",
      "properties": {
        "code": {
          "type": "string",
          "description": "Python code to execute. All variables from previous calls are available."
        }
      },
      "required": ["code"]
    }
  }
}
```

This is the same format smolagents uses (`get_tool_json_schema()`, `models.py:288`) and is directly compatible with OpenAI/Anthropic tool calling APIs.

### Security Considerations

1. **Import whitelist** — Only explicitly allowed modules can be imported. AST-level validation catches `import` and `from ... import` before execution. This blocks `os`, `subprocess`, `sys`, `socket`, `shutil`, etc.

2. **Builtin restrictions** — `exec`, `eval`, `compile`, `__import__`, `open`, `input` are removed from the execution namespace. This prevents sandbox escape via `__import__("os")`.

3. **Execution timeout** — `signal.SIGALRM` enforces a hard timeout. Prevents infinite loops and resource exhaustion. Note: this only works on Unix; on Windows, a `threading.Timer` fallback is needed.

4. **Output truncation** — Both stdout and return values are capped at `max_output_length` to prevent context window flooding.

5. **Limitations / known gaps**:
   - `signal.SIGALRM` doesn't interrupt blocking C extensions (e.g., `time.sleep` in C)
   - No memory limit enforcement (a code snippet could allocate unbounded memory)
   - No filesystem isolation — would need Docker/E2B for true sandboxing (as smolagents does with its remote executors)
   - `ast.walk` import checking can be bypassed via `getattr(__builtins__, '__import__')` if builtins aren't properly restricted

For production use, a **remote executor** (Docker container, E2B sandbox, or Wasm) is strongly recommended over local execution. The local executor above is suitable for development and trusted contexts only.

---

## 5. Open Questions

1. **Fallback parsing format**: When the provider doesn't support native tool calling, what text format should the library expect? smolagents uses `{"name": ..., "arguments": ...}` JSON blobs. Should we use the same, or something more structured (XML tags, markdown)?

2. **Code execution as plugin vs built-in**: Should `PythonInterpreter` ship with the core library or be a separate optional package? Including it adds complexity and security surface. Excluding it makes the library less useful out of the box.

3. **Parallel tool call semantics**: When the provider returns multiple tool calls, smolagents uses `ThreadPoolExecutor` by default. Should our library default to sequential (safer) or parallel (faster)? Pydantic-AI and mirascope execute sequentially.

4. **Tool result format for code execution**: The `PythonInterpreter` returns combined stdout + result as a string. Should it return structured data (`ExecutionResult` dataclass) that the agent serializes, or always a flat string? Structured data is richer but requires the `Agent` to know about tool-specific return types.

5. **State persistence across tool calls**: The `PythonInterpreter` maintains `_state` across calls. Should this be a tool-level concern or should the `Agent` manage shared state (like smolagents' `self.state` dict)?

6. **Remote executor interface**: If we later support Docker/E2B execution, should the `PythonInterpreter` accept an `executor` parameter (strategy pattern), or should remote execution be a separate tool class?
