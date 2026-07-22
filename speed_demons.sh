#!/bin/bash

# List of aircraft types missing from each trophy category
declare -a SPEED_DEMONS=('MIR2' 'MIRA' 'RFAL' 'LCA' 'F104' 'MG29' 'TOR' 'SB35' 'SB37')
declare -a HEAVY_WEIGHTS=("A345" "A346" "A124" "B743" "B779" "SLCH")
declare -a SCARCE_BOIS=("A169" "A19N" "A346" "A210" "AT45" "B773" "CRJX" "BN2P" "BR23" "ARJ2" "C919" "DH8C" "D228" "F100" "P68" "PA38" "DR40" "S92" "SU95" "ECHO" "ULAC")
declare -a RARE_BOIS=("M28" "CRER" "REMO" "SHAK" "S64" "TB10" "TB20" "AURA" "P212" "TL20" "SD4" "T154" "T204" "TUC" "EUPR" "F50" "F70" "LR55" "G109" "H269" "IL76" "BK11" "P1" "LNC4" "L410" "MI8" "RALL" "Z42" "CP10" "CRES" "Q4" "PC7" "BTB2" "NYNJ" "SKYR" "B736" "MD11" "RJ85" "RJ1H" "B463" "JS32" "JS41" "CL2T" "C295" "C337" "F406" "T303" "AJET" "ALTO" "LXR" "E110" "M346" "SF26" "AT3" "LGD" "BREE" "A189" "EH10" "AT3" "A310" "A318" "A338" "C235" "EC55" "EC75" "H160" "A160" "P300" "AN32" "AT43")

CACHE_FILE="aircraft_cache.txt"
FETCH_DATA=false

# Check if cache file is missing or older than 5 minutes (-mmin +5)
if [[ ! -f "$CACHE_FILE" ]]; then
    echo "--- No cache found. Initiating fresh query. ---"
    FETCH_DATA=true
elif [[ -n $(find "$CACHE_FILE" -mmin +5 2>/dev/null) ]]; then
    echo "--- Cache is older than 5 minutes. Updating data. ---"
    FETCH_DATA=true
else
    echo "--- Using fresh cached data (less than 5 minutes old). ---"
fi

# Only query the API if we need to
if [[ "$FETCH_DATA" == true ]]; then
    # Clear out the old cache file
    > "$CACHE_FILE"
    
    echo "--- Starting ADS-B Query ---"
    declare -a LIST=("SPEED_DEMONS" "HEAVY_WEIGHTS" "SCARCE_BOIS" "RARE_BOIS")
    for GROUP in "${LIST[@]}"; do
        echo "--- Searching: $GROUP ---"
        TYPE_LIST="$GROUP[@]"
        for TYPE in "${!TYPE_LIST}"; do
            # Query the API
            RESPONSE=$(curl -s "https://api.airplanes.live/v2/type/$TYPE")

            # Check if the "ac" list is null or empty
            COUNT=$(echo "$RESPONSE" | jq '.ac | length')

            if [[ -z "$COUNT" || "$COUNT" -eq 0 ]]; then
                echo "[$TYPE]: No Aircraft Found"
            else
                echo "[$TYPE]: Found $COUNT aircraft"
                
                # Read lat, lon, type, and description line by line from jq output
                while IFS='|' read -r lat lon type desc; do
                    # Strict check: ensure lat and lon are non-empty and not literal "null"
                    if [[ -n "$lat" && -n "$lon" && "$lat" != "null" && "$lon" != "null" ]]; then
                        echo "$lat|$lon|$type|$desc|$GROUP" >> "$CACHE_FILE"
                    fi
                done < <(echo "$RESPONSE" | jq -r '.ac[] | [ (.lat // "null"), (.lon // "null"), (.t // "Unknown"), ((.desc // "Unknown") | gsub("\\|"; " ")) ] | join("|")')
            fi
            sleep 1
        done
    done
    echo "--- Query Complete ---"
fi

echo "--- Finding Clusters by Unique Aircraft Types ---"

if [[ ! -s "$CACHE_FILE" ]]; then
    echo "No aircraft with valid coordinates found in cache."
else
    # Use inline Python to find clusters and their nearest airports
    python3 - "$CACHE_FILE" << 'EOF'
import sys, math, csv, os, urllib.request
from collections import Counter

cache_file_path = sys.argv[1]
SEARCH_RADIUS_KM = 80.0  # Adjust this to simulate the zoom-level/viewport size of your game screen
AIRPORT_FILE = "airports_cache.csv"

# Haversine formula to calculate true geographical distance
def calculate_distance(lat1, lon1, lat2, lon2):
    R = 6371.0 # Earth radius in km
    dlat = math.radians(lat2 - lat1)
    dlon = math.radians(lon2 - lon1)
    a = math.sin(dlat / 2)**2 + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(dlon / 2)**2
    c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))
    return R * c

# 1. Download the OurAirports database if we don't already have it
if not os.path.exists(AIRPORT_FILE):
    print(f"Downloading global airport dataset (this only happens once)...", file=sys.stderr)
    try:
        urllib.request.urlretrieve("https://davidmegginson.github.io/ourairports-data/airports.csv", AIRPORT_FILE)
    except Exception as e:
        print(f"Failed to download airport data: {e}", file=sys.stderr)

# 2. Load medium and large airports into memory
airports = []
if os.path.exists(AIRPORT_FILE):
    with open(AIRPORT_FILE, "r", encoding="utf-8") as f:
        reader = csv.DictReader(f)
        for row in reader:
            if row["type"] in ("medium_airport", "large_airport"):
                try:
                    airports.append({
                        "name": row["name"],
                        "ident": row["ident"],
                        "lat": float(row["latitude_deg"]),
                        "lon": float(row["longitude_deg"])
                    })
                except ValueError:
                    pass

# 3. Load all aircraft into a master list
all_aircraft = []
with open(cache_file_path, "r") as f:
    for i, line in enumerate(f):
        line = line.strip()
        if not line: continue
        
        parts = line.split("|")
        if len(parts) < 5:
            continue
            
        lat_str = parts[0]
        lon_str = parts[1]
        ac_type = parts[2]
        group = parts[-1]
        desc = "|".join(parts[3:-1])  # Rejoin in case description had additional pipes
        
        # Safely convert coordinates
        try:
            lat = float(lat_str)
            lon = float(lon_str)
        except ValueError:
            continue  # Skip any malformed entries
        
        # Merge type and desc for a clean display name
        if desc and desc != "Unknown":
            display_name = f"{ac_type} - {desc}"
        else:
            display_name = ac_type
            
        all_aircraft.append({
            "id": i,
            "icao_type": ac_type,       # Used for uniqueness math
            "display_name": display_name, # Used for terminal output
            "group": group,
            "lat": lat,
            "lon": lon
        })

if not all_aircraft:
    print("No valid aircraft records parsed from cache.")
    sys.exit(0)

# 4. Build clusters by drawing a circle around every single aircraft
clusters = []
for center_ac in all_aircraft:
    nearby = []
    unique_types = set()
    for other_ac in all_aircraft:
        dist = calculate_distance(center_ac['lat'], center_ac['lon'], other_ac['lat'], other_ac['lon'])
        if dist <= SEARCH_RADIUS_KM:
            nearby.append(other_ac)
            unique_types.add(other_ac['icao_type'])
    
    clusters.append({
        "center_lat": center_ac['lat'],
        "center_lon": center_ac['lon'],
        "total_count": len(nearby),
        "unique_count": len(unique_types),
        "aircraft_list": nearby
    })

# 5. Sort clusters primarily by highest UNIQUE types, then by total aircraft as a tiebreaker
clusters.sort(key=lambda x: (x['unique_count'], x['total_count']), reverse=True)

# 6. Filter out overlapping clusters
used_aircraft_ids = set()
top_clusters = []

for cluster in clusters:
    unclaimed = [ac for ac in cluster['aircraft_list'] if ac['id'] not in used_aircraft_ids]
    unclaimed_unique_types = set(ac['icao_type'] for ac in unclaimed)
    
    # If the majority of this cluster's UNIQUE types are still unclaimed, keep it!
    if len(unclaimed_unique_types) >= max(1, cluster['unique_count'] * 0.5):
        top_clusters.append({
            "lat": cluster["center_lat"],
            "lon": cluster["center_lon"],
            "unique_count": len(unclaimed_unique_types),
            "total_count": len(unclaimed),
            "aircraft": unclaimed
        })
        for ac in unclaimed:
            used_aircraft_ids.add(ac['id'])
            
    if len(top_clusters) == 5:
        break

# Function to find the nearest airport to a given coordinate
def get_nearest_airport(lat, lon, airports):
    if not airports:
        return "Airport data unavailable"
        
    min_dist = float('inf')
    nearest_apt = "Unknown"
    
    for apt in airports:
        dist = calculate_distance(lat, lon, apt['lat'], apt['lon'])
        if dist < min_dist:
            min_dist = dist
            nearest_apt = f"{apt['ident']} ({apt['name']})"
            
    return nearest_apt

# 7. Print the results
print(f"\nViewport constraint: {SEARCH_RADIUS_KM} km radius\n")
for i, cluster in enumerate(top_clusters, 1):
    nearest_airport = get_nearest_airport(cluster['lat'], cluster['lon'], airports)
    
    print(f"🔴 Cluster {i}")
    print(f"ℹ️ {cluster['unique_count']} UNIQUE aircraft types! ({cluster['total_count']} total targets)")
    print(f"📍 Center Coordinates: {cluster['lat']:.5f}, {cluster['lon']:.5f}")
    print(f"✈️ Nearest Airport: {nearest_airport}")
    
    # Group the output nicely using display_name
    type_counts = Counter([f"{ac['display_name']} ({ac['group']})" for ac in cluster['aircraft']])
    for ac_desc, count in type_counts.most_common():
        if count > 1:
            print(f"    * {count}x {ac_desc}")
        else:
            print(f"    * {ac_desc}")
    print("")
EOF
fi