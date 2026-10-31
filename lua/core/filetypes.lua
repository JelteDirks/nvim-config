vim.notify("lua/core/filetypes.lua")

-- Apple project files that Neovim does not recognise on its own. Info.plist
-- and .swiftinterface files are already detected.
vim.filetype.add({
  extension = {
    entitlements = "xml", -- property list
    xcprivacy = "xml",    -- privacy manifest, also a property list
    xcproj = "json",      -- Xcode 27.2's JSON project format
    xcstrings = "json",   -- String Catalog
    metal = "metal",      -- Metal Shading Language; parsed as C++, see treesitter.lua
  },
  filename = {
    ["Package.resolved"] = "json",
  },
})
