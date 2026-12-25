-- Single-line UTF-8 text that can be represented in XML 1.0.
local M={}
function M.valid(value,maximum)
  if type(value)~='string' or #value==0 or #value>maximum then return false end
  local ok,valid=pcall(function()
    for _,cp in utf8.codes(value) do
      if cp<0x20 or (cp>=0xd800 and cp<=0xdfff) or cp==0xfffe or cp==0xffff
          or cp>0x10ffff then return false end
    end
    return true
  end)
  return ok and valid
end
return M
