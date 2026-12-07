local fuzzyScore = noctalia.fuzzyScore
local limit = 4

local function score(query, app)
  local nameScore = fuzzyScore(query, app.name)
  if nameScore then
    return 3000 + 5 * nameScore + (if app.name:lower():sub(1, #query) == query then 500 else 0)
  end

  local genericScore = fuzzyScore(query, app.generic)
  local best = if genericScore then genericScore * 2 else -math.huge
  for _, term in ipairs(app.terms) do
    local termScore = fuzzyScore(query, term)
    if termScore then
      best = math.max(best, termScore)
    end
  end
  return best
end

return function(apps, query)
  local hits, scores = table.create(limit), table.create(limit)
  for _, app in ipairs(apps) do
    local rank = score(query, app)
    local count = #hits
    if rank > -math.huge and (count < limit or rank > scores[count]) then
      local i = math.min(count + 1, limit)
      while i > 1 and rank > scores[i - 1] do
        hits[i], scores[i] = hits[i - 1], scores[i - 1]
        i -= 1
      end
      hits[i], scores[i] = app, rank
    end
  end
  return hits
end
