-- Small strict JSON codec for the project's controlled persisted schema.
local J = {}
local function quote(s)
  return '"' .. s:gsub('[%z\1-\31\\"]', function(c)
    local m = {['\\']='\\\\',['"']='\\"',['\n']='\\n',['\r']='\\r',['\t']='\\t'}
    return m[c] or string.format('\\u%04x', c:byte())
  end) .. '"'
end
function J.encode(v)
  local t=type(v)
  if t=='nil' then return 'null' elseif t=='boolean' or t=='number' then return tostring(v)
  elseif t=='string' then return quote(v) elseif t~='table' then error('unsupported JSON value') end
  local array=true; local n=0
  for k in pairs(v) do if type(k)~='number' or k<1 or k%1~=0 then array=false else n=math.max(n,k) end end
  local out={}
  if array then for i=1,n do out[i]=J.encode(v[i]) end; return '['..table.concat(out,',')..']' end
  for k,val in pairs(v) do out[#out+1]=quote(k)..':'..J.encode(val) end
  table.sort(out); return '{'..table.concat(out,',')..'}'
end
function J.decode(s)
  local p=1
  local function ws() while s:sub(p,p):match('%s') do p=p+1 end end
  local value
  local function str()
    p=p+1; local out={}
    while p<=#s do local c=s:sub(p,p); p=p+1
      if c=='"' then return table.concat(out)
      elseif c=='\\' then local e=s:sub(p,p); p=p+1; local map={['"']='"',['\\']='\\',['/']='/',b='\b',f='\f',n='\n',r='\r',t='\t'}
        if e=='u' then local h=s:sub(p,p+3); p=p+4; out[#out+1]=utf8.char(tonumber(h,16)) else out[#out+1]=assert(map[e],'bad escape') end
      else out[#out+1]=c end
    end; error('unterminated string')
  end
  value=function()
    ws(); local c=s:sub(p,p)
    if c=='"' then return str() elseif c=='{' then p=p+1; local o={}; ws(); if s:sub(p,p)=='}' then p=p+1; return o end
      repeat ws(); local k=str(); ws(); assert(s:sub(p,p)==':'); p=p+1; o[k]=value(); ws(); c=s:sub(p,p); p=p+1; if c=='}' then break end; assert(c==',') until false; return o
    elseif c=='[' then p=p+1; local a={}; ws(); if s:sub(p,p)==']' then p=p+1; return a end
      repeat a[#a+1]=value(); ws(); c=s:sub(p,p); p=p+1; if c==']' then break end; assert(c==',') until false; return a
    else local token=s:match('^-?[%d%.eE%+]+',p); if token then p=p+#token; return assert(tonumber(token)) end
      if s:sub(p,p+3)=='true' then p=p+4; return true end
      if s:sub(p,p+4)=='false' then p=p+5; return false end
      if s:sub(p,p+3)=='null' then p=p+4; return nil end
      error('bad JSON at '..p)
    end
  end
  local v=value(); ws(); assert(p>=#s,'trailing JSON'); return v
end
return J
