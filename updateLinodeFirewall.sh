#!/bin/bash

# Script to update only SSH rules in Linode firewall with current public IP

# Function to get current public IP address
get_public_ip() {
    PUBLIC_IP=$(curl -s https://api.ipify.org)
    
    if [ -z "$PUBLIC_IP" ]; then
        PUBLIC_IP=$(curl -s https://ifconfig.me)
    fi
    
    if [ -z "$PUBLIC_IP" ]; then
        PUBLIC_IP=$(curl -s https://icanhazip.com)
    fi
    
    if [[ ! $PUBLIC_IP =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "Failed to obtain valid public IP address."
        exit 1
    fi
    
    echo "Current public IP address: $PUBLIC_IP"
    return 0
}

# Execute the function to get the IP
get_public_ip

# Add CIDR notation (/32 for a single IP)
PUBLIC_IP_CIDR="$PUBLIC_IP/32"
echo "IP with CIDR notation: $PUBLIC_IP_CIDR"

# Create an SSH rule template using jo with explicit string type for ports
SSH_RULE=$(jo -- -s ports=22 action=ACCEPT protocol=TCP label=accept-inbound-SSH description=null addresses=$(jo ipv4=$(jo -a "$PUBLIC_IP_CIDR")))
echo "Created SSH rule: $SSH_RULE"

# Get list of all firewalls
echo "Getting list of firewalls..."
FIREWALLS=$(linode-cli firewalls list --json)

# Parse the JSON to get firewall IDs
FIREWALL_IDS=$(echo $FIREWALLS | jq -r '.[].id')

# Loop through each firewall
for FW_ID in $FIREWALL_IDS; do
    echo "Checking firewall ID: $FW_ID"
    
    # Get rules for this firewall
    RULES=$(linode-cli firewalls rules-list $FW_ID --json)
    
    # Check if this firewall has port 22 rules
    if echo "$RULES" | grep -q '"ports": "22"'; then
        echo "Found SSH rule in firewall ID: $FW_ID"
        
        # Get the inbound and outbound policies
        INBOUND_POLICY=$(echo "$RULES" | jq -r '.[0].inbound_policy')
        OUTBOUND_POLICY=$(echo "$RULES" | jq -r '.[0].outbound_policy')
        
        # Filter out the SSH rule and keep other rules
        NON_SSH_RULES=$(echo "$RULES" | jq '.[0].inbound | map(select(.ports != "22"))')
        
        # Get outbound rules unchanged
        OUTBOUND_RULES=$(echo "$RULES" | jq '.[0].outbound')
        
        # Create new inbound rules with jo
        if [ "$NON_SSH_RULES" = "[]" ]; then
            # If there are no other rules, just use our SSH rule in an array
            NEW_INBOUND="[$SSH_RULE]"
        else
            # Create a temporary file for non-SSH rules
            TEMP_NON_SSH=$(mktemp)
            echo "$NON_SSH_RULES" > "$TEMP_NON_SSH"
            
            # Add SSH rule to the beginning of the array
            NEW_INBOUND=$(jq --argjson ssh "$SSH_RULE" '. = [$ssh] + .' "$TEMP_NON_SSH")
            
            # Clean up temporary file
            rm "$TEMP_NON_SSH"
        fi
        
        echo "Updating SSH rule in firewall $FW_ID to only allow access from $PUBLIC_IP_CIDR"
        
         linode-cli firewalls rules-update $FW_ID \
           --inbound_policy="$INBOUND_POLICY" \
           --outbound_policy="$OUTBOUND_POLICY" \
           --inbound="$NEW_INBOUND" \
           --outbound="$OUTBOUND_RULES"
    else
        echo "No SSH rules found in firewall ID: $FW_ID. Skipping."
    fi
done

echo "Script completed."
