-- 어썰트 스파이더트론 K2 호환
--  1) 장비 그리드(크기, 장비 범주)와 연료를 K2 스파이더트론에서 복사
--     (장비 슬롯 확장 설정이 켜져 있으면 크기는 10x9으로 고정)
--  2) 제조법을 K2 고급 탱크의 절반 수준으로 변경
--  3) 연구에 K2 고급 테크 카드를 요구하고, 그 카드를 해금하는 K2 연구를 선행 연구로 추가, 연구 비용 5000
--  4) 무기 변경 (설정): 대포 -> 어썰트 임펄스 소총, 기관총 -> 어썰트 중기관총 (개수 유지),
--     박격포·로켓 발사기·화염방사기 강화
--  5) 어썰트 로켓 발사기의 탄약 종류를 스파이더트론 로켓 발사기와 같게 (항상 적용)
-- 체력, 저항, 연속 발사 속도는 건드리지 않는다.
-- K2 값은 모두 로딩 때 K2 프로토타입에서 읽어 오고, 못 찾으면 로그를 남기고 해당 부분만 건너뛴다.

local ASSAULT = "assault_spidertron"        -- 개체 / 제조법 이름
local ASSAULT_TECH = "assault_spidertron_tech"
local REFERENCE = "spidertron"               -- 기준이 되는 K2 스파이더트론
local TANK_RECIPE = "kr-advanced-tank"       -- 기준이 되는 K2 고급 탱크 제조법
local TECH_CARD = "kr-advanced-tech-card"    -- K2 고급 테크 카드
-- 장비 슬롯 확장 설정이 켜져 있을 때의 그리드 크기
local GRID_WIDTH = 10
local GRID_HEIGHT = 9

local ASSAULT_ROCKET = "assault_spidertron_rocket_launcher"
local SPIDER_ROCKET = "spidertron-rocket-launcher-1"

-- 무기 교체 목록: 원본 무기 -> 새 무기 (K2 무기를 복사하고 수치는 고정값)
-- cooldown은 틱 단위 (60 / 초당 발사 수), damage_modifier 1.25 = 피해 +25%
local WEAPON_REPLACEMENTS = {
  {
    from = "assault_spidertron_cannon",
    base = "kr-impulse-rifle",
    name = "assault_spidertron_impulse_rifle",
    range = 60, cooldown = 40, damage_modifier = 1,
    -- 발사 위치를 스파이더트론 몸통에 맞춤
    projectile_center = { 0, 1.4 }, projectile_creation_distance = 0.8,
  },
  {
    from = "assault_spidertron-mg",
    base = "kr-anti-materiel-rifle",
    name = "assault_spidertron_heavy_machine_gun",
    range = 40, cooldown = 15, damage_modifier = 1.5,
  },
}

-- 원본 무기 강화: 적은 값만 고정값으로 바꾼다
local WEAPON_TWEAKS = {
  { name = "assault_spidertron-mortar", range = 100 },
  { name = "assault_spidertron_rocket_launcher", cooldown = 30 },
  { name = "assault_spidertron-flamer", range = 18, damage_modifier = 1.25 },
}

-- 제조법 수량 설정 (고급 탱크 기준)
local PROCESSING_UNIT_AMOUNT = 20
local IMERSIUM_GEAR_AMOUNT = 20
local IMERSIUM_PLATE_AMOUNT = 20
local TIME_DIVISOR = 2                       -- 제작 시간 = 고급 탱크의 1/2
local RESEARCH_COUNT = 5000                  -- 연구 비용 (연구 단위 수)

local function log_msg(text)
  log("[assault-spidertron-k2] " .. text)
end

local function find_item(name)
  for _, t in pairs({ "item", "item-with-entity-data", "tool", "item-with-inventory",
                      "item-with-label", "item-with-tags", "capsule", "ammo", "module" }) do
    local proto = data.raw[t] and data.raw[t][name]
    if proto then return proto end
  end
end

-- 재료 항목을 {종류, 이름, 수량}으로 읽는다 (배열형, 테이블형 모두 지원)
local function read_ingredient(ing)
  return ing.type or "item", ing.name or ing[1], ing.amount or ing[2]
end

------------------------------------------------------------------
-- 1) 그리드와 연료
------------------------------------------------------------------
local function patch_grid_and_fuel()
  local spiders = data.raw["spider-vehicle"]
  local grids = data.raw["equipment-grid"]
  if not (spiders and grids) then return end

  local assault = spiders[ASSAULT]
  local ref = spiders[REFERENCE]
  if not (assault and ref) then return end

  local ref_grid_name = ref.equipment_grid
  local ref_grid = ref_grid_name and grids[ref_grid_name]
  if not (ref_grid and ref_grid_name:find("^kr%-")) then
    log_msg("Krastorio 2 spidertron grid not found; grid/fuel skipped")
    return
  end

  local done = {}

  local own_name = assault.equipment_grid
  local own = own_name and grids[own_name]
  if own and own ~= ref_grid then
    local larger = settings.startup["asck-larger-grid"]
    if larger == nil or larger.value then
      own.width = GRID_WIDTH
      own.height = GRID_HEIGHT
    else
      own.width = ref_grid.width
      own.height = ref_grid.height
    end
    own.equipment_categories = table.deepcopy(ref_grid.equipment_categories)
    done[#done + 1] = "grid " .. own_name .. " = " .. tostring(own.width) .. "x" .. tostring(own.height)
  else
    log_msg("assault grid not found or already identical: " .. tostring(own_name))
  end

  if ref.energy_source then
    assault.energy_source = table.deepcopy(ref.energy_source)
    done[#done + 1] = "energy_source"
  end
  if ref.movement_energy_consumption then
    assault.movement_energy_consumption = ref.movement_energy_consumption
    done[#done + 1] = "movement_energy_consumption=" .. tostring(ref.movement_energy_consumption)
  end

  if #done > 0 then log_msg("applied: " .. table.concat(done, ", ")) end
end

------------------------------------------------------------------
-- 2) 제조법: K2 고급 탱크의 절반 (재료 두 가지는 대체)
------------------------------------------------------------------
local function is_vehicle_item(name)
  local item = find_item(name)
  local place = item and item.place_result
  if not place then return false end
  for _, t in pairs({ "car", "spider-vehicle", "locomotive" }) do
    if data.raw[t] and data.raw[t][place] then return true end
  end
  return false
end

local function patch_recipe()
  local recipes = data.raw["recipe"]
  local recipe = recipes and recipes[ASSAULT]
  local tank = recipes and recipes[TANK_RECIPE]
  if not (recipe and tank and tank.ingredients) then return end

  if not (find_item("processing-unit") and find_item("spidertron")) then
    log_msg("processing-unit or spidertron item not found; recipe skipped")
    return
  end

  local new = {}
  local found = { rare = false, gear = false, vehicle = false }

  for _, ing in pairs(tank.ingredients) do
    local itype, name, amount = read_ingredient(ing)
    if not (name and amount) then
      log_msg("unreadable ingredient in " .. TANK_RECIPE .. "; recipe skipped")
      return
    end
    if itype == "item" and name:find("rare%-metals") then
      new[#new + 1] = { type = "item", name = "processing-unit", amount = PROCESSING_UNIT_AMOUNT }
      found.rare = true
    elseif itype == "item" and name:find("imersium") and name:find("plate") then
      new[#new + 1] = { type = "item", name = name, amount = IMERSIUM_PLATE_AMOUNT }
    elseif itype == "item" and name:find("imersium") and name:find("gear") then
      new[#new + 1] = { type = "item", name = name, amount = IMERSIUM_GEAR_AMOUNT }
      found.gear = true
    elseif itype == "item" and is_vehicle_item(name) then
      new[#new + 1] = { type = "item", name = "spidertron", amount = 1 }
      found.vehicle = true
    else
      new[#new + 1] = { type = itype, name = name, amount = math.max(1, math.ceil(amount / 2)) }
    end
  end

  if not (found.rare and found.gear and found.vehicle) then
    log_msg("could not locate rare metals / imersium gear / vehicle in " .. TANK_RECIPE
      .. " (rare=" .. tostring(found.rare) .. ", gear=" .. tostring(found.gear)
      .. ", vehicle=" .. tostring(found.vehicle) .. "); recipe skipped")
    return
  end

  recipe.ingredients = new
  if tank.energy_required then
    recipe.energy_required = tank.energy_required / TIME_DIVISOR
  end

  local parts = {}
  for _, ing in pairs(new) do parts[#parts + 1] = ing.name .. " x" .. ing.amount end
  log_msg("recipe set: " .. table.concat(parts, ", ") .. " (time " .. tostring(recipe.energy_required) .. ")")
end

------------------------------------------------------------------
-- 3) 연구: 고급 테크 카드 요구 + 선행 연구 추가
------------------------------------------------------------------
local function recipe_makes_item(recipe, item_name)
  for _, res in pairs(recipe.results or {}) do
    local _, name = read_ingredient(res)
    if name == item_name then return true end
  end
  return recipe.result == item_name
end

local function patch_research()
  local techs = data.raw["technology"]
  local tech = techs and techs[ASSAULT_TECH]
  if not tech then return end

  local card_type
  for _, t in pairs({ "tool", "item", "item-with-entity-data", "capsule", "module" }) do
    if data.raw[t] and data.raw[t][TECH_CARD] then card_type = t break end
  end
  if not card_type then
    log_msg(TECH_CARD .. " not found; research skipped")
    return
  end

  -- 다른 연구가 이 카드를 연구 재료로 실제 쓰고 있어야 재료로 추가해도 안전하다
  local used = false
  for other_name, other in pairs(techs) do
    if other_name ~= ASSAULT_TECH and other.unit and other.unit.ingredients then
      for _, ing in pairs(other.unit.ingredients) do
        local _, name = read_ingredient(ing)
        if name == TECH_CARD then used = true end
      end
    end
  end
  log_msg(TECH_CARD .. " prototype type=" .. card_type
    .. ", used as research ingredient by other technologies=" .. tostring(used))

  local done = {}

  -- 연구 비용 고정
  local unit = tech.unit
  if unit then
    unit.count = RESEARCH_COUNT
    unit.count_formula = nil
    done[#done + 1] = "count " .. RESEARCH_COUNT
  end

  -- 연구 재료에 고급 테크 카드 추가
  if unit and unit.ingredients then
    local has = false
    for _, ing in pairs(unit.ingredients) do
      local _, name = read_ingredient(ing)
      if name == TECH_CARD then has = true end
    end
    if not has and used then
      table.insert(unit.ingredients, { TECH_CARD, 1 })
      done[#done + 1] = "ingredient " .. TECH_CARD
    elseif not used then
      log_msg("no technology uses " .. TECH_CARD .. " as ingredient; ingredient skipped")
    end
  else
    log_msg(ASSAULT_TECH .. " has no research unit (trigger tech?); ingredient skipped")
  end

  -- 고급 테크 카드 제작법을 해금하는 K2 연구를 선행 연구로 추가
  local card_recipes = {}
  for rname, recipe in pairs(data.raw["recipe"] or {}) do
    if recipe_makes_item(recipe, TECH_CARD) then card_recipes[rname] = true end
  end

  local candidates = {}
  for tname, t in pairs(techs) do
    if tname ~= ASSAULT_TECH then
      for _, effect in pairs(t.effects or {}) do
        if effect.type == "unlock-recipe" and card_recipes[effect.recipe] then
          candidates[#candidates + 1] = tname
          break
        end
      end
    end
  end
  table.sort(candidates)

  if #candidates == 0 then
    log_msg("no technology unlocking " .. TECH_CARD .. " found; prerequisite skipped")
  else
    tech.prerequisites = tech.prerequisites or {}
    local has_prereq = false
    for _, p in pairs(tech.prerequisites) do
      if p == candidates[1] then has_prereq = true end
    end
    if not has_prereq then
      table.insert(tech.prerequisites, candidates[1])
      done[#done + 1] = "prerequisite " .. candidates[1]
    end
    if #candidates > 1 then
      log_msg("multiple technologies unlock " .. TECH_CARD .. ": " .. table.concat(candidates, ", ")
        .. " (used " .. candidates[1] .. ")")
    end
  end

  if #done > 0 then log_msg("research applied: " .. table.concat(done, ", ")) end
end

------------------------------------------------------------------
-- 4) 무기 교체
------------------------------------------------------------------
local function make_gun(spec)
  local base = data.raw["gun"] and data.raw["gun"][spec.base]
  if not (base and base.attack_parameters) then return nil end
  local gun = table.deepcopy(base)
  gun.name = spec.name
  gun.localised_name = nil
  gun.localised_description = nil
  local ap = gun.attack_parameters
  ap.range = spec.range
  ap.cooldown = spec.cooldown
  ap.damage_modifier = spec.damage_modifier
  ap.min_range = nil
  if spec.projectile_center then ap.projectile_center = table.deepcopy(spec.projectile_center) end
  if spec.projectile_creation_distance then ap.projectile_creation_distance = spec.projectile_creation_distance end
  data:extend({ gun })
  return gun
end

local function patch_weapons()
  local spiders = data.raw["spider-vehicle"]
  local assault = spiders and spiders[ASSAULT]
  if not (assault and assault.guns) then return end

  for _, spec in pairs(WEAPON_REPLACEMENTS) do
    local slots = {}
    for i, g in pairs(assault.guns) do
      if g == spec.from then slots[#slots + 1] = i end
    end
    if #slots == 0 then
      log_msg(spec.from .. " not in weapon list (disabled in settings?); skipped")
    elseif not make_gun(spec) then
      log_msg(spec.base .. " not found; " .. spec.from .. " kept")
    else
      for _, i in pairs(slots) do assault.guns[i] = spec.name end
      log_msg("weapon applied: " .. spec.from .. " -> " .. spec.name .. " x" .. #slots)
    end
  end

  local guns = data.raw["gun"] or {}
  for _, tweak in pairs(WEAPON_TWEAKS) do
    local gun = guns[tweak.name]
    local ap = gun and gun.attack_parameters
    if not ap then
      log_msg(tweak.name .. " not found; tweak skipped")
    else
      local parts = {}
      for _, key in pairs({ "range", "cooldown", "damage_modifier" }) do
        if tweak[key] then
          ap[key] = tweak[key]
          parts[#parts + 1] = key .. "=" .. tostring(tweak[key])
        end
      end
      log_msg("weapon tweaked: " .. tweak.name .. " (" .. table.concat(parts, ", ") .. ")")
    end
  end
end

------------------------------------------------------------------
-- 5) 로켓 발사기 탄약 종류 = 스파이더트론 로켓 발사기
------------------------------------------------------------------
local function patch_rocket_ammo()
  local guns = data.raw["gun"] or {}
  local own = guns[ASSAULT_ROCKET]
  local ref = guns[SPIDER_ROCKET]
  if not (own and own.attack_parameters and ref and ref.attack_parameters) then
    log_msg(ASSAULT_ROCKET .. " or " .. SPIDER_ROCKET .. " not found; rocket ammo skipped")
    return
  end
  own.attack_parameters.ammo_category = ref.attack_parameters.ammo_category
  own.attack_parameters.ammo_categories = table.deepcopy(ref.attack_parameters.ammo_categories)
  local cats = ref.attack_parameters.ammo_categories or { ref.attack_parameters.ammo_category }
  log_msg("rocket ammo set: " .. table.concat(cats, ", "))
end

patch_grid_and_fuel()
patch_rocket_ammo()

-- 제조법과 연구 변경은 하나의 시작 설정으로 켜고 끈다 (기본: 켜짐)
local option = settings.startup["asck-recipe-and-research"]
if option == nil or option.value then
  patch_recipe()
  patch_research()
else
  log_msg("recipe and research changes disabled by setting")
end

-- 무기 변경 (기본: 켜짐)
local weapon_option = settings.startup["asck-weapon-changes"]
if weapon_option == nil or weapon_option.value then
  patch_weapons()
else
  log_msg("weapon changes disabled by setting")
end
