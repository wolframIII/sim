-- One reviewed public cue. The pinned encoder is supplied by the caller.
local M = {}
local profile_id = 'draft-sem32-v0'
local concept_id = 'concept-quiet-tone'
local surface = 'MUKA.'
local metadata = {version=true,kind=true,visibility=true,event_id=true,revision=true}
local function exact(t, keys)
  if type(t)~='table' or getmetatable(t)~=nil then return false end
  for k in pairs(t) do if not keys[k] then return false end end
  for k in pairs(keys) do if t[k]==nil then return false end end
  return true
end
local function valid(m)
  return exact(m,metadata) and m.version==1 and m.kind=='scene_beat'
    and m.visibility=='public' and type(m.event_id)=='string'
    and #m.event_id>0 and #m.event_id<=100 and not m.event_id:find('[^%w_.-]')
    and math.type(m.revision)=='integer' and m.revision>=0
end
local function copy(t) local r={};for k,v in pairs(t) do r[k]=v end;return r end
function M.new(codec, profile)
  assert(profile.id==profile_id, 'unsupported SEM32 profile')
  local sentence=assert(codec.parseConlang(surface))
  local canonical=assert(codec.encodeSEM32(sentence,profile))
  local envelope_keys={header=true,profile=true,payload=true}
  return {
    -- Report only mappings reviewed by this adapter. Codec vocabulary alone
    -- does not assign scene semantics or grant public visibility.
    capabilities=function(requested_profile)
      if requested_profile~=profile_id then return nil,'unsupported profile' end
      return {version=1,profile=profile_id,visibility='public',concepts={concept_id}}
    end,
    seal=function(header, concept)
      if not valid(header) or concept~=concept_id then return nil,'unsupported public beat' end
      return {header=copy(header),profile=profile_id,payload=canonical}
    end,
    open=function(envelope, expected_revision, seen)
      if not exact(envelope,envelope_keys) or not valid(envelope.header)
          or envelope.profile~=profile_id or type(envelope.payload)~='string'
          or #envelope.payload~=#canonical then return nil,'invalid public envelope' end
      if envelope.header.revision~=expected_revision then return nil,'stale revision' end
      if type(seen)~='table' or getmetatable(seen)~=nil then return nil,'invalid replay state' end
      if seen[envelope.header.event_id] then return nil,'duplicate event' end
      local decoded=codec.decodeSEM32(envelope.payload,profile)
      if not decoded or codec.renderConlang(decoded)~=surface or envelope.payload~=canonical then
        return nil,'unsupported packed cue'
      end
      -- The trusted caller marks this ID used only after its transaction commits.
      return {event_id=envelope.header.event_id,revision=envelope.header.revision,concept_id=concept_id}
    end,
  }
end
return M
