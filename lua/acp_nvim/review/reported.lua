local M = {}

local function add_unique(list, seen, value)
  if type(value) == "string" and value ~= "" and not seen[value] then
    seen[value], list[#list + 1] = true, value
  end
end

local function text_lines(text, predicate)
  local result = {}
  for line in (text or ""):gmatch("[^\r\n]+") do
    if predicate(line:lower()) then result[#result + 1] = line end
  end
  return result
end

function M.extract(events, root)
  local reported = { files = {}, tests = {}, warnings = {}, summary = nil }
  local files_seen, tests_seen, warnings_seen, agent_text = {}, {}, {}, {}
  for _, event in ipairs(events or {}) do
    if event.kind == "agent" and event.text then
      agent_text[#agent_text + 1] = event.text
      for _, line in ipairs(text_lines(event.text, function(value)
        return value:match("test") or value:match("passed") or value:match("failed")
      end)) do add_unique(reported.tests, tests_seen, line) end
      for _, line in ipairs(text_lines(event.text, function(value)
        return value:match("warning") or value:match("caution")
      end)) do add_unique(reported.warnings, warnings_seen, line) end
    elseif event.kind == "tool" and event.raw then
      for _, location in ipairs(event.raw.locations or {}) do
        local path = location.path
        if path and root and path:sub(1, #root + 1) == root .. "/" then path = path:sub(#root + 2) end
        add_unique(reported.files, files_seen, path)
      end
    end
  end
  if #agent_text > 0 then reported.summary = table.concat(agent_text, "") end
  return reported
end

function M.compare(reported, change_record)
  local actual, claimed, missing, unreported = {}, {}, {}, {}
  for _, item in ipairs((change_record and change_record.files) or {}) do actual[item.path] = true end
  for _, path in ipairs((reported and reported.files) or {}) do claimed[path] = true; if not actual[path] then missing[#missing + 1] = path end end
  for path in pairs(actual) do if not claimed[path] then unreported[#unreported + 1] = path end end
  table.sort(missing); table.sort(unreported)
  return { reported_not_detected = missing, detected_not_reported = unreported }
end

return M
