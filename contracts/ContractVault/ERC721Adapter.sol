// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "@openzeppelin/contracts/token/ERC721/utils/ERC721Holder.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/AccessControlEnumerable.sol";

/**
 * @title ERC721Adapter
 * @notice Standalone adapter for managing ERC721 NFT custody.
 * @dev    If you are using AssetAdapter (which handles both ERC721 + ERC1155),
 *         you do NOT need this contract. Use one or the other, not both.
 */
contract ERC721Adapter is
    ERC721Holder,
    ReentrancyGuard,
    AccessControlEnumerable
{
    // ============ Structs ============

    struct NFTDeposit {
        address contractAddress;
        uint256 tokenId;
        address depositor;
        uint256 depositTime;
        uint256 valuationInUSD; // in USD cents
        bool    isActive;
        string  metadata;       // IPFS hash or URI
    }

    // ============ State Variables ============

    address public vault;

    // contractAddress => tokenId => NFTDeposit
    mapping(address => mapping(uint256 => NFTDeposit)) public deposits;

    // Tracking
    address[] public nftContracts;
    mapping(address => uint256[]) private _tokenIdsByContract;

    // ✅ Guard mapping — prevents duplicate pushes to tracking arrays
    mapping(address => bool)                     public isTrackedContract;
    mapping(address => mapping(uint256 => bool)) public isTrackedToken;

    uint256 public totalDeposits;
    uint256 public activeDeposits;

    // ============ Events ============

    event NFTDeposited(
        address indexed contractAddress,
        uint256 indexed tokenId,
        address indexed depositor,
        uint256 valuationInUSD
    );

    event NFTWithdrawn(
        address indexed contractAddress,
        uint256 indexed tokenId,
        address indexed recipient
    );

    event NFTValuationUpdated(
        address indexed contractAddress,
        uint256 indexed tokenId,
        uint256 oldValuation,
        uint256 newValuation
    );

    event NFTTransferred(
        address indexed contractAddress,
        uint256 indexed tokenId,
        address indexed to
    );

    // ============ Modifiers ============

    modifier onlyVault() {
        require(msg.sender == vault, "Only vault can call");
        _;
    }

    // ============ Constructor ============

    constructor(address _vault) {
        require(_vault != address(0), "Invalid vault");
        vault = _vault;
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
    }

    // ============ Internal Deposit ============

    function _depositNFT(
        address _nftContract,
        uint256 _tokenId,
        address _depositor,
        uint256 _valuationInUSD,
        string memory _metadata
    ) internal {
        // CHECKS
        require(_nftContract != address(0), "Invalid NFT contract");
        require(_depositor   != address(0), "Invalid depositor");
        require(
            !deposits[_nftContract][_tokenId].isActive,
            "NFT already deposited"
        );

        // EFFECTS — state update before external call
        deposits[_nftContract][_tokenId] = NFTDeposit({
            contractAddress: _nftContract,
            tokenId:         _tokenId,
            depositor:       _depositor,
            depositTime:     block.timestamp,
            valuationInUSD:  _valuationInUSD,
            isActive:        true,
            metadata:        _metadata
        });

        // ✅ Track contract only once
        if (!isTrackedContract[_nftContract]) {
            isTrackedContract[_nftContract] = true;
            nftContracts.push(_nftContract);
        }

        // ✅ Track tokenId only once — guard prevents duplicate array entries
        if (!isTrackedToken[_nftContract][_tokenId]) {
            isTrackedToken[_nftContract][_tokenId] = true;
            _tokenIdsByContract[_nftContract].push(_tokenId);
        }

        totalDeposits++;
        activeDeposits++;

        // INTERACTIONS — external call last (CEI)
        IERC721(_nftContract).safeTransferFrom(
            _depositor,
            address(this),
            _tokenId
        );

        emit NFTDeposited(_nftContract, _tokenId, _depositor, _valuationInUSD);
    }

    // ============ Internal Withdrawal ============

    function _withdrawNFT(
        address _nftContract,
        uint256 _tokenId,
        address _recipient
    ) internal {
        // CHECKS
        require(_recipient != address(0),              "Invalid recipient");
        require(deposits[_nftContract][_tokenId].isActive, "NFT not active");

        // EFFECTS
        deposits[_nftContract][_tokenId].isActive = false;
        activeDeposits--;

        // INTERACTIONS
        IERC721(_nftContract).safeTransferFrom(
            address(this),
            _recipient,
            _tokenId
        );

        emit NFTWithdrawn(_nftContract, _tokenId, _recipient);
    }

    // ============ External Deposit ============

    /**
     * @notice Deposit a single ERC721 NFT. Called only by vault.
     */
    function depositNFT(
        address _nftContract,
        uint256 _tokenId,
        address _depositor,
        uint256 _valuationInUSD,
        string memory _metadata
    ) external onlyVault nonReentrant returns (bool) {
        _depositNFT(
            _nftContract,
            _tokenId,
            _depositor,
            _valuationInUSD,
            _metadata
        );
        return true;
    }

    /**
     * @notice Batch deposit multiple NFTs.
     * @dev    Calls internal _depositNFT — NOT this.depositNFT().
     *         Calling this.depositNFT() would be an external re-entrant
     *         call that trips nonReentrant and reverts every time.
     */
    function batchDepositNFT(
        address[] calldata _nftContracts,
        uint256[] calldata _tokenIds,
        address            _depositor,
        uint256[] calldata _valuations,
        string[]  calldata _metadata
    ) external onlyVault nonReentrant returns (bool) {
        require(
            _nftContracts.length == _tokenIds.length  &&
            _tokenIds.length     == _valuations.length &&
            _valuations.length   == _metadata.length,
            "Array length mismatch"
        );

        for (uint256 i = 0; i < _nftContracts.length; i++) {
            // ✅ internal call — no reentrancy issue, no nonReentrant conflict
            _depositNFT(
                _nftContracts[i],
                _tokenIds[i],
                _depositor,
                _valuations[i],
                _metadata[i]
            );
        }

        return true;
    }

    // ============ External Withdrawal ============

    /**
     * @notice Withdraw a single NFT. Called only by vault.
     */
    function withdrawNFT(
        address _nftContract,
        uint256 _tokenId,
        address _recipient
    ) external onlyVault nonReentrant returns (bool) {
        _withdrawNFT(_nftContract, _tokenId, _recipient);
        return true;
    }

    /**
     * @notice Batch withdraw NFTs.
     * @dev    Calls internal _withdrawNFT — NOT this.withdrawNFT().
     */
    function batchWithdrawNFT(
        address[] calldata _nftContracts,
        uint256[] calldata _tokenIds,
        address            _recipient
    ) external onlyVault nonReentrant returns (bool) {
        require(
            _nftContracts.length == _tokenIds.length,
            "Array length mismatch"
        );

        for (uint256 i = 0; i < _nftContracts.length; i++) {
            // ✅ internal call
            _withdrawNFT(_nftContracts[i], _tokenIds[i], _recipient);
        }

        return true;
    }

    // ============ Transfer ============

    /**
     * @notice Transfer NFT to another address and update depositor record.
     */
    function transferNFT(
        address _nftContract,
        uint256 _tokenId,
        address _to
    ) external onlyVault nonReentrant returns (bool) {
        require(_to != address(0), "Invalid recipient");
        require(deposits[_nftContract][_tokenId].isActive, "NFT not active");

        // EFFECTS — update depositor before transfer
        deposits[_nftContract][_tokenId].depositor = _to; // ✅ was missing

        // INTERACTIONS
        IERC721(_nftContract).safeTransferFrom(address(this), _to, _tokenId);

        emit NFTTransferred(_nftContract, _tokenId, _to);
        return true;
    }

    // ============ Valuation ============

    /**
     * @notice Update valuation for a deposited NFT.
     */
    function updateValuation(
        address _nftContract,
        uint256 _tokenId,
        uint256 _newValuation
    ) external onlyVault {
        require(
            deposits[_nftContract][_tokenId].isActive,
            "NFT not active"
        );

        uint256 oldValuation = deposits[_nftContract][_tokenId].valuationInUSD;
        deposits[_nftContract][_tokenId].valuationInUSD = _newValuation;

        emit NFTValuationUpdated(
            _nftContract,
            _tokenId,
            oldValuation,
            _newValuation
        );
    }

    /**
     * @notice Sum of all active NFT valuations.
     */
    function getTotalPortfolioValue() public view returns (uint256 total) {
        for (uint256 i = 0; i < nftContracts.length; i++) {
            address nftContract = nftContracts[i];
            uint256[] memory tokenIds = _tokenIdsByContract[nftContract];

            for (uint256 j = 0; j < tokenIds.length; j++) {
                NFTDeposit memory dep = deposits[nftContract][tokenIds[j]];
                if (dep.isActive) {
                    total += dep.valuationInUSD;
                }
            }
        }
    }

    // ============ Emergency ============

    /**
     * @notice Emergency sweep — sends all active NFTs to recipient.
     * @dev    CEI applied per iteration. activeDeposits zeroed after full sweep.
     */
    function emergencyWithdrawAll(address _recipient)
        external
        onlyVault
        nonReentrant
    {
        require(_recipient != address(0), "Invalid recipient");

        for (uint256 i = 0; i < nftContracts.length; i++) {
            address nftContract = nftContracts[i];
            uint256[] memory tokenIds = _tokenIdsByContract[nftContract];

            for (uint256 j = 0; j < tokenIds.length; j++) {
                NFTDeposit storage dep = deposits[nftContract][tokenIds[j]];

                if (!dep.isActive) continue;

                // EFFECTS before each external call
                dep.isActive = false;

                // INTERACTIONS
                IERC721(nftContract).safeTransferFrom(
                    address(this),
                    _recipient,
                    tokenIds[j]
                );

                emit NFTWithdrawn(nftContract, tokenIds[j], _recipient);
            }
        }

        // ✅ Only zero after full successful sweep
        activeDeposits = 0;
    }

    // ============ Query ============

    function getDepositInfo(address _nftContract, uint256 _tokenId)
        external view
        returns (
            address depositor,
            uint256 depositTime,
            uint256 valuationInUSD,
            bool    isActive,
            string memory metadata
        )
    {
        NFTDeposit memory dep = deposits[_nftContract][_tokenId];
        return (
            dep.depositor,
            dep.depositTime,
            dep.valuationInUSD,
            dep.isActive,
            dep.metadata
        );
    }

    function getTokenIdsByContract(address _nftContract)
        external view
        returns (uint256[] memory)
    {
        return _tokenIdsByContract[_nftContract];
    }

    function getActiveNFTsByContract(address _nftContract)
        external view
        returns (uint256[] memory)
    {
        uint256[] memory all = _tokenIdsByContract[_nftContract];
        uint256 count = 0;

        for (uint256 i = 0; i < all.length; i++) {
            if (deposits[_nftContract][all[i]].isActive) count++;
        }

        uint256[] memory active = new uint256[](count);
        uint256 idx = 0;

        for (uint256 i = 0; i < all.length; i++) {
            if (deposits[_nftContract][all[i]].isActive) {
                active[idx] = all[i];
                idx++;
            }
        }

        return active;
    }

    function getTrackedContracts() external view returns (address[] memory) {
        return nftContracts;
    }

    function getAdapterStats() external view returns (
        uint256 total,
        uint256 active,
        uint256 contractCount,
        uint256 totalValue
    ) {
        return (
            totalDeposits,
            activeDeposits,
            nftContracts.length,
            getTotalPortfolioValue() // ✅ internal call — not this.getTotalPortfolioValue()
        );
    }

    function isNFTActive(address _nftContract, uint256 _tokenId)
        external view
        returns (bool)
    {
        return deposits[_nftContract][_tokenId].isActive;
    }

    function getNFTsByDepositor(address _depositor)
        external view
        returns (address[] memory contracts, uint256[] memory tokenIds)
    {
        uint256 count = 0;

        for (uint256 i = 0; i < nftContracts.length; i++) {
            uint256[] memory tokens = _tokenIdsByContract[nftContracts[i]];
            for (uint256 j = 0; j < tokens.length; j++) {
                NFTDeposit memory dep = deposits[nftContracts[i]][tokens[j]];
                if (dep.depositor == _depositor && dep.isActive) count++;
            }
        }

        contracts = new address[](count);
        tokenIds  = new uint256[](count);
        uint256 idx = 0;

        for (uint256 i = 0; i < nftContracts.length; i++) {
            uint256[] memory tokens = _tokenIdsByContract[nftContracts[i]];
            for (uint256 j = 0; j < tokens.length; j++) {
                NFTDeposit memory dep = deposits[nftContracts[i]][tokens[j]];
                if (dep.depositor == _depositor && dep.isActive) {
                    contracts[idx] = nftContracts[i];
                    tokenIds[idx]  = tokens[j];
                    idx++;
                }
            }
        }
    }

    // ============ Interface Support ============

    // ✅ ERC721Holder does NOT have supportsInterface
    // ✅ Only AccessControlEnumerable needs to be in the override list here
    function supportsInterface(bytes4 interfaceId)
        public view
        override(AccessControlEnumerable)
        returns (bool)
    {
        return super.supportsInterface(interfaceId);
    }
}