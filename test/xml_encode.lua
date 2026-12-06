#!/usr/bin/env -S nvim --headless -l
-- Run from the repository root with xml2lua available on package.path:
--   nvim --headless -l test/xml_encode.lua

package.path = "lua/?.lua;lua/?/init.lua;" .. package.path

local xml_lang = require("videre.langs.xml")[2]
local config = require("videre.config").config

local function encode(obj)
    return table.concat(xml_lang.Encode(obj), "\n")
end

config.xml_inline_attributes = true
config.xml_attribute_prefix = "@"

local encoded = encode({
    root = {
        ["@version"] = "1",
        title = "A & B <test>",
        item = { "one", "two" },
        empty = {},
    },
})

assert(encoded:find('<root version="1">', 1, true), encoded)
assert(encoded:find("<title>A &amp; B &lt;test&gt;</title>", 1, true), encoded)
assert(encoded:find("<item>one</item>", 1, true), encoded)
assert(encoded:find("<item>two</item>", 1, true), encoded)
assert(encoded:find("<empty/>", 1, true), encoded)
assert(not encoded:find("<@", 1, true), encoded)

local source = '<root><item id="a">one</item><item id="b">two &amp; three</item></root>'
local decoded = xml_lang.Decode(source)
local round_tripped = xml_lang.Decode(encode(decoded))
local items = round_tripped.root.item
assert(#items == 2)
assert(items[1]["@id"] == "a")
assert(items[1][1] == "one")
assert(items[2]["@id"] == "b")
assert(items[2][1] == "two & three")

assert(xml_lang.ParseVal('"line\\nnext"') == "line\nnext")
assert(xml_lang.ParseVal("plain text") == "plain text")
local pair = xml_lang.ParseKeyVal("@id=42")
assert(pair[1] == "@id" and pair[2] == "42")
assert(xml_lang.ParseKey("title") == "title")

local example = assert(io.open("test/test.xml", "r"))
local example_source = example:read("*a")
example:close()
local example_tree = xml_lang.Decode(example_source)
local example_output = encode(example_tree)
local example_again = xml_lang.Decode(example_output)
assert(example_again.root ~= nil)
assert(example_again.root.example ~= nil)

print("XML encode/round-trip checks passed, including test/test.xml")
