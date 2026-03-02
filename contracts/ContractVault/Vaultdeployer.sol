// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./FractionalVault.sol";
import "./QuadraticGovernancelogic.sol";
import "./ERC721Adapter.sol";
import "./ERC1155Adapter.sol";

/**
 * @title VaultDeployer
 * @notice Deployment script for the Universal Vault system
 * @dev Deploy this contract to set up the entire fractionalization system
 */
contract VaultDeployer {
    FractionalVault public vault;
    QuadraticGovernancelogic public governance;
    ERC721Adapter public erc721Adapter;
    ERC1155Adapter public erc1155Adapter;

    event SystemDeployed(
        address vault,
        address governance,
        address erc721Adapter,
        address erc1155Adapter
    );

    constructor() {
        // 1. Deploy Governance
        governance = new QuadraticGovernancelogic();

        // 2. Deploy Universal Vault
        vault = new FractionalVault(address(governance));

        // 3. Deploy Adapters
        erc721Adapter = new ERC721Adapter();
        erc1155Adapter = new ERC1155Adapter();

        // 4. Register adapters with vault
        vault.registerAdapter(address(erc721Adapter));
        vault.registerAdapter(address(erc1155Adapter));

        emit SystemDeployed(
            address(vault),
            address(governance),
            address(erc721Adapter),
            address(erc1155Adapter)
        );
    }

    /**
     * @notice Get all deployed contract addresses
     */
    function getAddresses()
        external
        view
        returns (
            address _vault,
            address _governance,
            address _erc721Adapter,
            address _erc1155Adapter
        )
    {
        return (
            address(vault),
            address(governance),
            address(erc721Adapter),
            address(erc1155Adapter)
        );
    }
}
