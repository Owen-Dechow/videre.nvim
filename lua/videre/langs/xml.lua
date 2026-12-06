local utils = require("videre.utils")

local M = {}

local xml = require("xml2lua")

local ok, tree = pcall(require, "xmlhandler.tree")
if not ok then
    tree = require "xml2lua.xmlhandler.tree"
end

M[1] = { "xml" }

-- Move each `_attr` entry into its parent as "<prefix>name" (existing child keys win).
---@param node any parsed XML node (tables are recursed into, anything else is ignored)
---@param prefix string
local function inline_attrs(node, prefix)
    if type(node) ~= "table" then
        return
    end
    local attrs = node._attr
    node._attr = nil
    for _, child in pairs(node) do
        inline_attrs(child, prefix)
    end
    if type(attrs) == "table" then
        for k, v in pairs(attrs) do
            local key = prefix .. k
            if node[key] == nil then
                node[key] = v
            end
        end
    end
end

---@param value any
---@return string
local function escape_text(value)
    return tostring(value)
        :gsub("&", "&amp;")
        :gsub("<", "&lt;")
        :gsub(">", "&gt;")
end

---@param value any
---@return string
local function escape_attr(value)
    return escape_text(value):gsub('"', "&quot;")
end

---@param node table
---@return string[]
local function sorted_keys(node)
    local keys = {}
    for key in pairs(node) do
        if type(key) == "string" then
            keys[#keys + 1] = key
        end
    end
    table.sort(keys)
    return keys
end

---@param node table
---@param prefix string
---@return table<string, any>
local function attribute_map(node, prefix)
    local attrs = {}
    if type(node._attr) == "table" then
        for key, value in pairs(node._attr) do
            attrs[key] = value
        end
    end
    if prefix ~= "" then
        for key, value in pairs(node) do
            if type(key) == "string" and key:sub(1, #prefix) == prefix then
                local name = key:sub(#prefix + 1)
                if name ~= "" then
                    attrs[name] = value
                end
            end
        end
    end
    return attrs
end

---@param key string
---@param prefix string
---@return boolean
local function is_attribute_key(key, prefix)
    return key == "_attr"
        or (prefix ~= "" and key:sub(1, #prefix) == prefix and #key > #prefix)
end

---@param name string
---@param attrs table<string, any>
---@return string
local function opening_tag(name, attrs)
    local parts = { "<", name }
    for _, attr_name in ipairs(sorted_keys(attrs)) do
        parts[#parts + 1] = " " .. attr_name .. '="' .. escape_attr(attrs[attr_name]) .. '"'
    end
    return table.concat(parts)
end

---@param name string
---@param value any
---@param level integer
---@param lines string[]
---@param prefix string
local function encode_value(name, value, level, lines, prefix)
    local indent = string.rep("  ", level)

    if value == nil or value == vim.NIL then
        lines[#lines + 1] = indent .. "<" .. name .. "/>"
        return
    end

    if type(value) ~= "table" then
        lines[#lines + 1] = indent .. opening_tag(name, {}) .. ">" .. escape_text(value) .. "</" .. name .. ">"
        return
    end

    -- A Lua array under an element name means repeated XML child elements.
    local array_only = #value > 0
    for key in pairs(value) do
        if type(key) ~= "number" then
            array_only = false
            break
        end
    end
    if array_only then
        for i = 1, #value do
            encode_value(name, value[i], level, lines, prefix)
        end
        return
    end

    local attrs = attribute_map(value, prefix)
    local text_parts = {}
    for i = 1, #value do
        if value[i] ~= nil and value[i] ~= vim.NIL then
            text_parts[#text_parts + 1] = escape_text(value[i])
        end
    end
    local text = table.concat(text_parts)
    local children = {}
    for _, key in ipairs(sorted_keys(value)) do
        if not is_attribute_key(key, prefix) then
            children[#children + 1] = key
        end
    end

    if text == "" and #children == 0 then
        lines[#lines + 1] = indent .. opening_tag(name, attrs) .. "/>"
        return
    end

    if #children == 0 then
        lines[#lines + 1] = indent .. opening_tag(name, attrs) .. ">" .. text .. "</" .. name .. ">"
        return
    end

    lines[#lines + 1] = indent .. opening_tag(name, attrs) .. ">"
    if text ~= "" then
        lines[#lines + 1] = string.rep("  ", level + 1) .. text
    end
    for _, child_name in ipairs(children) do
        encode_value(child_name, value[child_name], level + 1, lines, prefix)
    end
    lines[#lines + 1] = indent .. "</" .. name .. ">"
end

---@param obj table
---@return string[]
local function encode(obj)
    local cfg = require("videre.config").config
    local prefix = cfg.xml_inline_attributes and cfg.xml_attribute_prefix or ""
    local lines = {}
    for _, root_name in ipairs(sorted_keys(obj)) do
        encode_value(root_name, obj[root_name], 0, lines, prefix)
    end
    return lines
end

---@param text string
---@return string
local function parse_val(text)
    local trimmed = vim.trim(text)
    if trimmed:sub(1, 1) == '"' then
        local ok, value = pcall(vim.json.decode, trimmed)
        if not ok or type(value) ~= "string" then
            error("XML values must be text; use a quoted JSON string or plain text.")
        end
        return value
    end
    return text
end

---@param key string
---@return string
local function validate_key(key)
    if key == "" or key:find("[%s<>&=]") or key == "@" then
        error("Enter an element name, or @attribute without spaces.")
    end
    return key
end

---@param text string
---@return string
local function parse_key(text)
    return validate_key(vim.trim(text))
end

---@param text string
---@return [string, string]
local function parse_key_val(text)
    local key, value = text:match("^([^=]+)=(.*)$")
    if key == nil then
        error("Use element=text, for example title=My title or @id=42.")
    end
    return { parse_key(key), parse_val(value) }
end

---@type LangSpec
M[2] = {
    ft = "xml",
    Decode = function(xml_text)
        local handler = tree:new()
        local parser = xml.parser(handler)
        parser:parse(xml_text)
        local cfg = require("videre.config").config
        if cfg.xml_inline_attributes then
            inline_attrs(handler.root, cfg.xml_attribute_prefix)
        end
        return handler.root
    end,
    Encode = encode,
    name = "XML",
    ValueAsString = function(val, t, is_key)
        if is_key then
            return tostring(val)
        end

        if t == "array" then
            return "</>"
        elseif t == "object" then
            return "< <>"
        elseif t == "null" then
            return "*"
        elseif t == "bool" then
            return val and "true" or "false"
        elseif t == "number" then
            return tostring(val)
        elseif t == "string" then
            ---@diagnostic disable-next-line: param-type-mismatch
            return '"' .. utils.EscapeString(val) .. '"'
        else
            return tostring(val)
        end
    end,
    ParseVal = parse_val,
    ParseKey = parse_key,
    ParseKeyVal = parse_key_val,
    val_exe = { "// Enter XML text (plain text or a quoted JSON string):", "My value" },
    key_exe = { "// Enter an element name or @attribute:", "title / @id" },
    key_val_exe = { "// Enter element=text or @attribute=value:", "title=My title" },
}

return M
