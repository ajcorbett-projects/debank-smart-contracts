// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {DeBank} from "../src/DeBank.sol";

contract DeployDeBank is Script {
    struct NetworkConfig {
        string name;
        address usdc;
        address aUsdc;
        address aavePool;
    }

    function getNetworkConfig() public view returns (NetworkConfig memory) {
        if (block.chainid == 84532) {
            // Base Sepolia (L2)
            return NetworkConfig({
                name: "Base Sepolia",
                usdc: 0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f,
                aUsdc: 0x10F1A9D11CDf50041f3f8cB7191CBE2f31750ACC,
                aavePool: 0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27
            });
        } else if (block.chainid == 11155111) {
            // Ethereum Sepolia (L1)
            return NetworkConfig({
                name: "Ethereum Sepolia",
                usdc: 0x94a9D9AC8a22534E3FaCa9F4e7F2E2cf85d5E4C8,
                aUsdc: 0x16dA4541aD1807f4443d92D26044C1147406EB80,
                aavePool: 0x6Ae43d3271ff6888e7Fc43Fd7321a503ff738951
            });
        } else {
            revert("Unsupported chain ID: pass Base Sepolia (84532) or Ethereum Sepolia (11155111) RPC");
        }
    }

    function run() external returns (DeBank bank) {
        NetworkConfig memory config = getNetworkConfig();
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");

        vm.startBroadcast(deployerPrivateKey);

        bank = new DeBank(
            config.usdc,
            config.aUsdc,
            config.aavePool
        );

        vm.stopBroadcast();

        console2.log("Network:", config.name);
        console2.log("Chain ID:", block.chainid);
        console2.log("DeBank Deployed Address:", address(bank));
        console2.log("Owner:", bank.owner());
    }
}

