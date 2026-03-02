// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC1155/IERC1155.sol";
import "@openzeppelin/contracts/token/ERC1155/utils/ERC1155Holder.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";

/**
 * @title ERC1155Adapter
 * @notice Adapter for managing ERC1155 multi-tokens in vaults
 * @dev Handles deposits, withdrawals, and tracking of ERC1155 tokens
 */
contract ERC1155Adapter is ERC1155Holder, ReentrancyGuard {
    // ============ Structs ============

    struct TokenDeposit {
        address contractAddress;
        uint256 tokenId;
        uint256 amount;
        address depositor;
        uint256 depositTime;
        uint256 valuationPerToken; // Value per token in wei
        bool isActive;
        string metadata;
    }

    struct DepositKey {
        address contractAddress;
        uint256 tokenId;
        address depositor;
    }

    // ============ State Variables ============

    address public vault;
    
    // contractAddress => tokenId => depositor => TokenDeposit
    mapping(address => mapping(uint256 => mapping(address => TokenDeposit))) public deposits;
    
    // Tracking
    address[] public tokenContracts;
    mapping(address => uint256[]) public tokenIdsByContract;
    mapping(address => mapping(uint256 => bool)) public isTrackedToken;
    mapping(address => bool) public isTrackedContract;
    
    uint256 public totalDeposits;
    uint256 public activeDeposits;
    
    // Valuation oracle
    address public valuationOracle;
    
    // ============ Events ============

    event TokenDeposited(
        address indexed contractAddress,
        uint256 indexed tokenId,
        address indexed depositor,
        uint256 amount,
        uint256 valuationPerToken
    );
    
    event TokenWithdrawn(
        address indexed contractAddress,
        uint256 indexed tokenId,
        address indexed recipient,
        uint256 amount
    );
    
    event TokenValuationUpdated(
        address indexed contractAddress,
        uint256 indexed tokenId,
        uint256 oldValuation,
        uint256 newValuation
    );

    event TokenTransferred(
        address indexed contractAddress,
        uint256 indexed tokenId,
        address indexed to,
        uint256 amount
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
    }

    // ============ Deposit Functions ============

    /**
     * @notice Deposit ERC1155 tokens
     * @param _tokenContract Address of the token contract
     * @param _tokenId Token ID to deposit
     * @param _amount Amount to deposit
     * @param _depositor Address of the depositor
     * @param _valuationPerToken Value per token in wei
     * @param _metadata IPFS hash or metadata URI
     */
    function depositToken(
        address _tokenContract,
        uint256 _tokenId,
        uint256 _amount,
        address _depositor,
        uint256 _valuationPerToken,
        string memory _metadata
    ) external onlyVault nonReentrant returns (bool) {
        require(_tokenContract != address(0), "Invalid token contract");
        require(_depositor != address(0), "Invalid depositor");
        require(_amount > 0, "Amount must be > 0");

        // Transfer tokens to adapter
        IERC1155(_tokenContract).safeTransferFrom(
            _depositor,
            address(this),
            _tokenId,
            _amount,
            ""
        );

        TokenDeposit storage deposit = deposits[_tokenContract][_tokenId][_depositor];

        if (deposit.isActive) {
            // Add to existing deposit
            deposit.amount += _amount;
            deposit.valuationPerToken = _valuationPerToken; // Update valuation
        } else {
            // Create new deposit
            deposit.contractAddress = _tokenContract;
            deposit.tokenId = _tokenId;
            deposit.amount = _amount;
            deposit.depositor = _depositor;
            deposit.depositTime = block.timestamp;
            deposit.valuationPerToken = _valuationPerToken;
            deposit.isActive = true;
            deposit.metadata = _metadata;
            
            totalDeposits++;
            activeDeposits++;
        }

        // Track contract and token
        if (!isTrackedContract[_tokenContract]) {
            tokenContracts.push(_tokenContract);
            isTrackedContract[_tokenContract] = true;
        }

        if (!isTrackedToken[_tokenContract][_tokenId]) {
            tokenIdsByContract[_tokenContract].push(_tokenId);
            isTrackedToken[_tokenContract][_tokenId] = true;
        }

        emit TokenDeposited(
            _tokenContract,
            _tokenId,
            _depositor,
            _amount,
            _valuationPerToken
        );
        
        return true;
    }

    /**
     * @notice Batch deposit multiple token types
     */
    function batchDepositToken(
        address _tokenContract,
        uint256[] calldata _tokenIds,
        uint256[] calldata _amounts,
        address _depositor,
        uint256[] calldata _valuations,
        string[] calldata _metadata
    ) external onlyVault nonReentrant returns (bool) {
        require(
            _tokenIds.length == _amounts.length &&
            _amounts.length == _valuations.length &&
            _valuations.length == _metadata.length,
            "Array length mismatch"
        );

        // Use safeBatchTransferFrom for efficiency
        IERC1155(_tokenContract).safeBatchTransferFrom(
            _depositor,
            address(this),
            _tokenIds,
            _amounts,
            ""
        );

        for (uint256 i = 0; i < _tokenIds.length; i++) {
            TokenDeposit storage deposit = deposits[_tokenContract][_tokenIds[i]][_depositor];

            if (deposit.isActive) {
                deposit.amount += _amounts[i];
                deposit.valuationPerToken = _valuations[i];
            } else {
                deposit.contractAddress = _tokenContract;
                deposit.tokenId = _tokenIds[i];
                deposit.amount = _amounts[i];
                deposit.depositor = _depositor;
                deposit.depositTime = block.timestamp;
                deposit.valuationPerToken = _valuations[i];
                deposit.isActive = true;
                deposit.metadata = _metadata[i];
                
                totalDeposits++;
                activeDeposits++;
            }

            if (!isTrackedToken[_tokenContract][_tokenIds[i]]) {
                tokenIdsByContract[_tokenContract].push(_tokenIds[i]);
                isTrackedToken[_tokenContract][_tokenIds[i]] = true;
            }

            emit TokenDeposited(
                _tokenContract,
                _tokenIds[i],
                _depositor,
                _amounts[i],
                _valuations[i]
            );
        }

        if (!isTrackedContract[_tokenContract]) {
            tokenContracts.push(_tokenContract);
            isTrackedContract[_tokenContract] = true;
        }

        return true;
    }

    // ============ Withdrawal Functions ============

    /**
     * @notice Withdraw tokens
     * @param _tokenContract Token contract address
     * @param _tokenId Token ID to withdraw
     * @param _amount Amount to withdraw
     * @param _depositor Original depositor
     * @param _recipient Address to send tokens to
     */
    function withdrawToken(
        address _tokenContract,
        uint256 _tokenId,
        uint256 _amount,
        address _depositor,
        address _recipient
    ) external onlyVault nonReentrant returns (bool) {
        require(_recipient != address(0), "Invalid recipient");
        require(_amount > 0, "Amount must be > 0");

        TokenDeposit storage deposit = deposits[_tokenContract][_tokenId][_depositor];
        require(deposit.isActive, "Deposit not active");
        require(deposit.amount >= _amount, "Insufficient balance");

        deposit.amount -= _amount;

        if (deposit.amount == 0) {
            deposit.isActive = false;
            activeDeposits--;
        }

        // Transfer tokens
        IERC1155(_tokenContract).safeTransferFrom(
            address(this),
            _recipient,
            _tokenId,
            _amount,
            ""
        );

        emit TokenWithdrawn(_tokenContract, _tokenId, _recipient, _amount);
        return true;
    }

    /**
     * @notice Batch withdraw tokens
     */
    function batchWithdrawToken(
        address _tokenContract,
        uint256[] calldata _tokenIds,
        uint256[] calldata _amounts,
        address _depositor,
        address _recipient
    ) external onlyVault nonReentrant returns (bool) {
        require(_tokenIds.length == _amounts.length, "Array length mismatch");
        require(_recipient != address(0), "Invalid recipient");

        for (uint256 i = 0; i < _tokenIds.length; i++) {
            TokenDeposit storage deposit = deposits[_tokenContract][_tokenIds[i]][_depositor];
            require(deposit.isActive, "Deposit not active");
            require(deposit.amount >= _amounts[i], "Insufficient balance");

            deposit.amount -= _amounts[i];

            if (deposit.amount == 0) {
                deposit.isActive = false;
                activeDeposits--;
            }

            emit TokenWithdrawn(_tokenContract, _tokenIds[i], _recipient, _amounts[i]);
        }

        // Batch transfer
        IERC1155(_tokenContract).safeBatchTransferFrom(
            address(this),
            _recipient,
            _tokenIds,
            _amounts,
            ""
        );

        return true;
    }

    // ============ Transfer Functions ============

    /**
     * @notice Transfer tokens to another address
     */
    function transferToken(
        address _tokenContract,
        uint256 _tokenId,
        uint256 _amount,
        address _to
    ) external onlyVault nonReentrant returns (bool) {
        require(_to != address(0), "Invalid recipient");
        require(_amount > 0, "Amount must be > 0");

        IERC1155(_tokenContract).safeTransferFrom(
            address(this),
            _to,
            _tokenId,
            _amount,
            ""
        );

        emit TokenTransferred(_tokenContract, _tokenId, _to, _amount);
        return true;
    }

    // ============ Valuation Functions ============

    /**
     * @notice Update token valuation
     */
    function updateValuation(
        address _tokenContract,
        uint256 _tokenId,
        address _depositor,
        uint256 _newValuation
    ) external onlyVault {
        TokenDeposit storage deposit = deposits[_tokenContract][_tokenId][_depositor];
        require(deposit.isActive, "Deposit not active");

        uint256 oldValuation = deposit.valuationPerToken;
        deposit.valuationPerToken = _newValuation;

        emit TokenValuationUpdated(_tokenContract, _tokenId, oldValuation, _newValuation);
    }

    /**
     * @notice Set valuation oracle
     */
    function setValuationOracle(address _oracle) external onlyVault {
        valuationOracle = _oracle;
    }

    /**
     * @notice Get total portfolio value
     */
    function getTotalPortfolioValue() external view returns (uint256) {
        uint256 totalValue = 0;

        for (uint256 i = 0; i < tokenContracts.length; i++) {
            address tokenContract = tokenContracts[i];
            uint256[] memory tokenIds = tokenIdsByContract[tokenContract];

            for (uint256 j = 0; j < tokenIds.length; j++) {
                uint256 tokenId = tokenIds[j];
                
                // Sum all depositor balances for this token
                // Note: This is a simplified approach. In production, you'd track depositors
                uint256 totalBalance = IERC1155(tokenContract).balanceOf(
                    address(this),
                    tokenId
                );
                
                // Get average valuation (simplified)
                // In production, track per-depositor
                if (totalBalance > 0) {
                    totalValue += totalBalance; // Placeholder
                }
            }
        }

        return totalValue;
    }

    // ============ Query Functions ============

    /**
     * @notice Get deposit info
     */
    function getDepositInfo(
        address _tokenContract,
        uint256 _tokenId,
        address _depositor
    )
        external
        view
        returns (
            uint256 amount,
            uint256 depositTime,
            uint256 valuationPerToken,
            bool isActive,
            string memory metadata
        )
    {
        TokenDeposit memory deposit = deposits[_tokenContract][_tokenId][_depositor];
        return (
            deposit.amount,
            deposit.depositTime,
            deposit.valuationPerToken,
            deposit.isActive,
            deposit.metadata
        );
    }

    /**
     * @notice Get balance of specific token for depositor
     */
    function getBalance(
        address _tokenContract,
        uint256 _tokenId,
        address _depositor
    ) external view returns (uint256) {
        return deposits[_tokenContract][_tokenId][_depositor].amount;
    }

    /**
     * @notice Get all token IDs for a contract
     */
    function getTokenIdsByContract(address _tokenContract)
        external
        view
        returns (uint256[] memory)
    {
        return tokenIdsByContract[_tokenContract];
    }

    /**
     * @notice Get all tracked contracts
     */
    function getTrackedContracts() external view returns (address[] memory) {
        return tokenContracts;
    }

    /**
     * @notice Get adapter statistics
     */
    function getAdapterStats() external view returns (
        uint256 total,
        uint256 active,
        uint256 contractCount,
        uint256 totalValue
    ) {
        return (
            totalDeposits,
            activeDeposits,
            tokenContracts.length,
            this.getTotalPortfolioValue()
        );
    }

    /**
     * @notice Check if deposit is active
     */
    function isDepositActive(
        address _tokenContract,
        uint256 _tokenId,
        address _depositor
    ) external view returns (bool) {
        return deposits[_tokenContract][_tokenId][_depositor].isActive;
    }

    /**
     * @notice Get total value for depositor
     */
    function getDepositorValue(address _depositor) external view returns (uint256) {
        uint256 totalValue = 0;

        for (uint256 i = 0; i < tokenContracts.length; i++) {
            address tokenContract = tokenContracts[i];
            uint256[] memory tokenIds = tokenIdsByContract[tokenContract];

            for (uint256 j = 0; j < tokenIds.length; j++) {
                TokenDeposit memory deposit = deposits[tokenContract][tokenIds[j]][_depositor];
                if (deposit.isActive) {
                    totalValue += deposit.amount * deposit.valuationPerToken;
                }
            }
        }

        return totalValue;
    }

    // ============ Emergency Functions ============

    /**
     * @notice Emergency withdraw all tokens
     */
    function emergencyWithdrawAll(address _recipient)
        external
        onlyVault
        nonReentrant
    {
        require(_recipient != address(0), "Invalid recipient");

        for (uint256 i = 0; i < tokenContracts.length; i++) {
            address tokenContract = tokenContracts[i];
            uint256[] memory tokenIds = tokenIdsByContract[tokenContract];

            for (uint256 j = 0; j < tokenIds.length; j++) {
                uint256 balance = IERC1155(tokenContract).balanceOf(
                    address(this),
                    tokenIds[j]
                );

                if (balance > 0) {
                    IERC1155(tokenContract).safeTransferFrom(
                        address(this),
                        _recipient,
                        tokenIds[j],
                        balance,
                        ""
                    );
                }
            }
        }

        activeDeposits = 0;
    }
}
