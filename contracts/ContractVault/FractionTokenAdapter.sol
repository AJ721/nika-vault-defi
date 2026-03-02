// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";

/**
 * @title FractionalTokenAdapter
 * @notice Adapter for creating and managing fractional ownership tokens
 * @dev Creates ERC20 tokens representing fractional ownership of assets
 */
contract FractionalTokenAdapter is ReentrancyGuard {
    // ============ Structs ============

    struct FractionalToken {
        address tokenAddress;
        string name;
        string symbol;
        uint256 totalSupply;
        uint256 maxSupply;
        address underlyingAsset;     // Address of underlying asset
        uint256 underlyingTokenId;   // Token ID if NFT
        bool isActive;
        uint256 createdAt;
        mapping(address => uint256) holders;
    }

    struct FractionConfig {
        uint256 minFractionSize;     // Minimum fraction that can be traded
        uint256 buybackThreshold;    // Threshold for automatic buyback
        bool transferable;
        bool burnable;
    }

    // ============ State Variables ============

    address public vault;
    
    mapping(address => FractionalToken) public fractionalTokens;
    mapping(address => FractionConfig) public fractionConfigs;
    
    address[] public allFractionalTokens;
    uint256 public totalFractionalTokens;
    
    // ============ Events ============

    event FractionalTokenCreated(
        address indexed tokenAddress,
        string name,
        string symbol,
        uint256 totalSupply,
        address indexed underlyingAsset
    );
    
    event FractionsIssued(
        address indexed token,
        address indexed recipient,
        uint256 amount
    );
    
    event FractionsBurned(
        address indexed token,
        address indexed burner,
        uint256 amount
    );
    
    event FractionsTransferred(
        address indexed token,
        address indexed from,
        address indexed to,
        uint256 amount
    );

    event BuybackExecuted(
        address indexed token,
        address indexed holder,
        uint256 amount,
        uint256 value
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

    // ============ Token Creation ============

    /**
     * @notice Create a new fractional token
     * @param _name Token name
     * @param _symbol Token symbol
     * @param _totalSupply Initial total supply
     * @param _maxSupply Maximum supply (0 for unlimited)
     * @param _underlyingAsset Address of underlying asset
     * @param _underlyingTokenId Token ID if underlying is NFT
     */
    function createFractionalToken(
        string memory _name,
        string memory _symbol,
        uint256 _totalSupply,
        uint256 _maxSupply,
        address _underlyingAsset,
        uint256 _underlyingTokenId,
        FractionConfig memory _config
    ) external onlyVault nonReentrant returns (address) {
        require(_totalSupply > 0, "Supply must be > 0");
        require(_maxSupply == 0 || _totalSupply <= _maxSupply, "Supply exceeds max");

        // Deploy new ERC20 token
        FractionalERC20 newToken = new FractionalERC20(
            _name,
            _symbol,
            address(this)
        );

        address tokenAddress = address(newToken);

        // Initialize fractional token data
        FractionalToken storage ft = fractionalTokens[tokenAddress];
        ft.tokenAddress = tokenAddress;
        ft.name = _name;
        ft.symbol = _symbol;
        ft.totalSupply = _totalSupply;
        ft.maxSupply = _maxSupply;
        ft.underlyingAsset = _underlyingAsset;
        ft.underlyingTokenId = _underlyingTokenId;
        ft.isActive = true;
        ft.createdAt = block.timestamp;

        // Set configuration
        fractionConfigs[tokenAddress] = _config;

        // Mint initial supply to adapter
        newToken.mint(address(this), _totalSupply);

        // Track token
        allFractionalTokens.push(tokenAddress);
        totalFractionalTokens++;

        emit FractionalTokenCreated(
            tokenAddress,
            _name,
            _symbol,
            _totalSupply,
            _underlyingAsset
        );

        return tokenAddress;
    }

    // ============ Fraction Management ============

    /**
     * @notice Issue fractions to a recipient
     * @param _token Fractional token address
     * @param _recipient Address to receive fractions
     * @param _amount Amount of fractions to issue
     */
    function issueFractions(
        address _token,
        address _recipient,
        uint256 _amount
    ) external onlyVault nonReentrant returns (bool) {
        require(_recipient != address(0), "Invalid recipient");
        require(fractionalTokens[_token].isActive, "Token not active");
        require(_amount > 0, "Amount must be > 0");

        FractionalToken storage ft = fractionalTokens[_token];
        FractionConfig memory config = fractionConfigs[_token];

        require(_amount >= config.minFractionSize, "Below minimum size");

        // Transfer from adapter to recipient
        FractionalERC20(_token).transfer(_recipient, _amount);

        // Update holder tracking
        ft.holders[_recipient] += _amount;

        emit FractionsIssued(_token, _recipient, _amount);
        return true;
    }

    /**
     * @notice Burn fractions
     * @param _token Fractional token address
     * @param _holder Address holding fractions
     * @param _amount Amount to burn
     */
    function burnFractions(
        address _token,
        address _holder,
        uint256 _amount
    ) external onlyVault nonReentrant returns (bool) {
        require(fractionalTokens[_token].isActive, "Token not active");
        require(_amount > 0, "Amount must be > 0");
        require(fractionConfigs[_token].burnable, "Token not burnable");

        FractionalToken storage ft = fractionalTokens[_token];
        require(ft.holders[_holder] >= _amount, "Insufficient balance");

        // Burn tokens
        FractionalERC20(_token).burnFrom(_holder, _amount);

        // Update tracking
        ft.holders[_holder] -= _amount;
        ft.totalSupply -= _amount;

        emit FractionsBurned(_token, _holder, _amount);
        return true;
    }

    /**
     * @notice Mint additional fractions (if under max supply)
     * @param _token Fractional token address
     * @param _amount Amount to mint
     */
    function mintAdditionalFractions(
        address _token,
        uint256 _amount
    ) external onlyVault nonReentrant returns (bool) {
        FractionalToken storage ft = fractionalTokens[_token];
        require(ft.isActive, "Token not active");
        
        if (ft.maxSupply > 0) {
            require(
                ft.totalSupply + _amount <= ft.maxSupply,
                "Exceeds max supply"
            );
        }

        // Mint to adapter
        FractionalERC20(_token).mint(address(this), _amount);
        ft.totalSupply += _amount;

        return true;
    }

    // ============ Buyback Functions ============

    /**
     * @notice Execute buyback of fractions
     * @param _token Fractional token address
     * @param _holder Address to buy from
     * @param _amount Amount to buy back
     * @param _pricePerFraction Price per fraction in wei
     */
    function executeBuyback(
        address _token,
        address _holder,
        uint256 _amount,
        uint256 _pricePerFraction
    ) external payable onlyVault nonReentrant returns (bool) {
        require(fractionalTokens[_token].isActive, "Token not active");
        
        uint256 totalValue = _amount * _pricePerFraction;
        require(msg.value >= totalValue, "Insufficient payment");

        // Transfer fractions to adapter
        FractionalERC20(_token).transferFrom(_holder, address(this), _amount);

        // Pay holder
        (bool success, ) = _holder.call{value: totalValue}("");
        require(success, "Payment failed");

        // Refund excess
        if (msg.value > totalValue) {
            (success, ) = msg.sender.call{value: msg.value - totalValue}("");
            require(success, "Refund failed");
        }

        emit BuybackExecuted(_token, _holder, _amount, totalValue);
        return true;
    }

    /**
     * @notice Check if buyback threshold is met
     * @param _token Fractional token address
     * @param _holder Address to check
     */
    function shouldExecuteBuyback(address _token, address _holder)
        external
        view
        returns (bool)
    {
        FractionalToken storage ft = fractionalTokens[_token];
        FractionConfig memory config = fractionConfigs[_token];
        
        uint256 holderBalance = ft.holders[_holder];
        uint256 holderPercentage = (holderBalance * 10000) / ft.totalSupply;
        
        return holderPercentage >= config.buybackThreshold;
    }

    // ============ Configuration ============

    /**
     * @notice Update fraction configuration
     */
    function updateFractionConfig(
        address _token,
        FractionConfig memory _config
    ) external onlyVault {
        require(fractionalTokens[_token].isActive, "Token not active");
        fractionConfigs[_token] = _config;
    }

    /**
     * @notice Deactivate fractional token
     */
    function deactivateToken(address _token) external onlyVault {
        fractionalTokens[_token].isActive = false;
    }

    // ============ Query Functions ============

    /**
     * @notice Get token info
     */
    function getTokenInfo(address _token)
        external
        view
        returns (
            string memory name,
            string memory symbol,
            uint256 totalSupply,
            uint256 maxSupply,
            address underlyingAsset,
            uint256 underlyingTokenId,
            bool isActive,
            uint256 createdAt
        )
    {
        FractionalToken storage ft = fractionalTokens[_token];
        return (
            ft.name,
            ft.symbol,
            ft.totalSupply,
            ft.maxSupply,
            ft.underlyingAsset,
            ft.underlyingTokenId,
            ft.isActive,
            ft.createdAt
        );
    }

    /**
     * @notice Get holder balance
     */
    function getHolderBalance(address _token, address _holder)
        external
        view
        returns (uint256)
    {
        return fractionalTokens[_token].holders[_holder];
    }

    /**
     * @notice Get all fractional tokens
     */
    function getAllTokens() external view returns (address[] memory) {
        return allFractionalTokens;
    }

    /**
     * @notice Get fraction configuration
     */
    function getFractionConfig(address _token)
        external
        view
        returns (FractionConfig memory)
    {
        return fractionConfigs[_token];
    }

    /**
     * @notice Get holder percentage
     */
    function getHolderPercentage(address _token, address _holder)
        external
        view
        returns (uint256)
    {
        FractionalToken storage ft = fractionalTokens[_token];
        if (ft.totalSupply == 0) return 0;
        return (ft.holders[_holder] * 10000) / ft.totalSupply;
    }

    // ============ Emergency Functions ============

    /**
     * @notice Emergency withdraw fractions
     */
    function emergencyWithdrawFractions(
        address _token,
        address _recipient,
        uint256 _amount
    ) external onlyVault nonReentrant {
        require(_recipient != address(0), "Invalid recipient");
        FractionalERC20(_token).transfer(_recipient, _amount);
    }
}

/**
 * @title FractionalERC20
 * @notice ERC20 token representing fractional ownership
 */
contract FractionalERC20 is ERC20, ERC20Burnable {
    address public adapter;

    modifier onlyAdapter() {
        require(msg.sender == adapter, "Only adapter");
        _;
    }

    constructor(
        string memory _name,
        string memory _symbol,
        address _adapter
    ) ERC20(_name, _symbol) {
        adapter = _adapter;
    }

    function mint(address _to, uint256 _amount) external onlyAdapter {
        _mint(_to, _amount);
    }

    function burnFrom(address _account, uint256 _amount) public override {
        require(
            msg.sender == adapter || msg.sender == _account,
            "Not authorized"
        );
        _burn(_account, _amount);
    }
}
