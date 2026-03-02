// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./FractionalVault.sol";
import "./ERC721Adapter.sol";
import "./ERC1155Adapter.sol";
import "./IAssetAdapter.sol";

/**
 * @title DemoVault
 * @notice Demonstration vault with tutorial tracking for testing/education.
 * @dev    Inherits FractionalVault. Does NOT redeclare assetAdapter — it is
 *         already declared in FractionalVault and set via the constructor.
 *
 *         Constructor signature matches FractionalVault exactly:
 *           (name, symbol, gitcoinPassport, minScore, penalty, adapterAddress)
 *
 *         nftAdapter is an ERC721Adapter instance injected after deployment
 *         via initializeDemoAdapters(). It is separate from assetAdapter
 *         (which is the IAssetAdapter used by the parent for ERC721/ERC1155).
 */
contract DemoVault is FractionalVault {

    // ============ State Variables ============

    /// @notice Dedicated ERC721Adapter for demo-specific NFT custody queries.
    ERC721Adapter public nftAdapter;

    /// @notice Dedicated ERC1155Adapter for demo-specific multi-token custody queries.
    ERC1155Adapter public erc1155Adapter;

    bool    public demoMode;
    uint256 public demoCredits;

    mapping(address => bool) public hasUsedDemo;

    // Tutorial tracking
    mapping(address => mapping(string => bool)) public completedTutorials;
    string[] public availableTutorials;

    // Simple depositor list for analytics
    address[] private _depositors;
    mapping(address => bool) private _isDepositor;

    // ============ Events ============

    event DemoInitialized(address indexed user);
    event TutorialCompleted(address indexed user, string tutorial);
    event DemoCreditsAwarded(address indexed user, uint256 amount);
    event DemoAdaptersInitialized(address nftAdapter, address erc1155Adapter);

    // ============ Constructor ============

    /**
     * @param _name                Vault / token name.
     * @param _symbol              Vault / token symbol.
     * @param _gitcoinPassport     Gitcoin Passport decoder address.
     * @param _minimumPassportScore Minimum score for verified voters.
     * @param _unverifiedPenalty   Penalty in basis points for unverified voters.
     * @param _adapterAddress      IAssetAdapter address (used by parent for deposits).
     */
    constructor(
        string memory _name,
        string memory _symbol,
        address _gitcoinPassport,
        uint256 _minimumPassportScore,
        uint256 _unverifiedPenalty,
        address _adapterAddress
    )
        FractionalVault(
            _name,
            _symbol,
            _gitcoinPassport,
            _minimumPassportScore,
            _unverifiedPenalty,
            _adapterAddress
        )
    {
        demoMode   = true;
        demoCredits = 0.01 ether; // Small default credit for testing

        availableTutorials.push("deposit_nft");
        availableTutorials.push("deposit_erc1155");
        availableTutorials.push("create_fractions");
        availableTutorials.push("propose_buyout");
        availableTutorials.push("cast_vote");
    }

    // ============ Initialization ============

    /**
     * @notice Set the ERC721Adapter and ERC1155Adapter used for demo deposits.
     * @dev    Separate from assetAdapter (parent's IAssetAdapter).
     *         Can only be called by DEFAULT_ADMIN_ROLE.
     */
    function initializeDemoAdapters(address _nftAdapter, address _erc1155Adapter)
        external
        onlyRole(DEFAULT_ADMIN_ROLE)
    {
        require(_nftAdapter     != address(0), "Invalid nft adapter");
        require(_erc1155Adapter != address(0), "Invalid erc1155 adapter");
        nftAdapter     = ERC721Adapter(_nftAdapter);
        erc1155Adapter = ERC1155Adapter(_erc1155Adapter);
        emit DemoAdaptersInitialized(_nftAdapter, _erc1155Adapter);
    }

    // ============ Internal Helpers ============

    /**
     * @notice Track a depositor address once.
     */
    function _trackDepositor(address _user) internal {
        if (!_isDepositor[_user]) {
            _isDepositor[_user] = true;
            _depositors.push(_user);
        }
    }

    /**
     * @notice Mark a tutorial complete for msg.sender (no-op if already done).
     */
    function _markTutorialComplete(string memory _tutorial) internal {
        if (completedTutorials[msg.sender][_tutorial]) return;
        completedTutorials[msg.sender][_tutorial] = true;
        emit TutorialCompleted(msg.sender, _tutorial);
    }

    // ============ Demo Session ============

    /**
     * @notice Start a demo session and receive test credits.
     * @dev    Contract must be funded with ETH by the admin first.
     */
    function startDemoVault() external nonReentrant {
        require(demoMode,"Demo mode disabled");
        require(!hasUsedDemo[msg.sender],"Demo already started");
        require(address(this).balance >= demoCredits, "Insufficient demo funds");

        hasUsedDemo[msg.sender] = true;
        _trackDepositor(msg.sender);

        emit DemoInitialized(msg.sender);

        if (demoCredits > 0) {
            (bool ok, ) = msg.sender.call{value: demoCredits}("");
            require(ok, "Credit transfer failed");
            emit DemoCreditsAwarded(msg.sender, demoCredits);
        }
    }

    // ============ Tutorial Functions ============

    /**
     * @notice Manually mark a tutorial as complete.
     */
    function completeTutorial(string memory _tutorial)
        external
    {
        require(!completedTutorials[msg.sender][_tutorial], "Already completed");
        _markTutorialComplete(_tutorial);
    }

    /**
     * @notice Admin: reset all tutorial progress for a user.
     */
    function resetDemo(address _user)
        external
        onlyRole(VAULT_ADMIN_ROLE)
    {
        hasUsedDemo[_user] = false;
        for (uint256 i = 0; i < availableTutorials.length; i++) {
            completedTutorials[_user][availableTutorials[i]] = false;
        }
    }

    // ============ Demo Deposit Wrappers ============

    /**
     * @notice Demo ERC721 deposit — routes through parent depositERC721
     *         and marks the tutorial complete.
     * @dev    Caller must have approved the IAssetAdapter for the token.
     */
    function demoDepositNFT(
        address _nftContract,
        uint256 _tokenId,
        uint256 _fractionsToMint
    ) external {
        _trackDepositor(msg.sender);

        // Delegate to parent — handles adapter call, minting, and events
        // We call the external function on ourselves so modifiers run correctly.
        // Because FractionalVault.depositERC721 is external we use this pattern:
        this.depositERC721(_nftContract, _tokenId, _fractionsToMint);

        _markTutorialComplete("deposit_nft");
    }

    /**
     * @notice Demo ERC1155 deposit — routes through parent depositERC1155.
     */
    function demoDepositERC1155(
        address _nftContract,
        uint256 _tokenId,
        uint256 _amount,
        uint256 _fractionsToMint
    ) external {
        _trackDepositor(msg.sender);

        this.depositERC1155(_nftContract, _tokenId, _amount, _fractionsToMint);

        _markTutorialComplete("deposit_erc1155");
    }

    // ============ View Functions ============

    /**
     * @notice Get tutorial progress for a user.
     */
    function getTutorialProgress(address _user)
        external
        view
        returns (string[] memory tutorials, bool[] memory completed)
    {
        tutorials = new string[](availableTutorials.length);
        completed = new bool[](availableTutorials.length);

        for (uint256 i = 0; i < availableTutorials.length; i++) {
            tutorials[i] = availableTutorials[i];
            completed[i] = completedTutorials[_user][availableTutorials[i]];
        }
    }

    /**
     * @notice Get the next incomplete tutorial for a user.
     */
    function getNextTutorial(address _user)
        external
        view
        returns (string memory)
    {
        for (uint256 i = 0; i < availableTutorials.length; i++) {
            if (!completedTutorials[_user][availableTutorials[i]]) {
                return availableTutorials[i];
            }
        }
        return "all_completed";
    }

    /**
     * @notice Human-readable description for a tutorial slug.
     */
    function getTutorialDescription(string memory _tutorial)
        external
        pure
        returns (string memory)
    {
        bytes32 h = keccak256(bytes(_tutorial));

        if (h == keccak256(bytes("deposit_nft")))
            return "Learn how to deposit an ERC721 NFT and receive vault fractions";
        if (h == keccak256(bytes("deposit_erc1155")))
            return "Learn how to deposit ERC1155 tokens and receive vault fractions";
        if (h == keccak256(bytes("create_fractions")))
            return "Learn how fractional ownership tokens represent vault assets";
        if (h == keccak256(bytes("propose_buyout")))
            return "Learn how to propose a buyout of all vault assets";
        if (h == keccak256(bytes("cast_vote")))
            return "Learn how to cast a quadratic vote on a buyout proposal";

        return "Unknown tutorial";
    }

    /**
     * @notice Full demo status for a user.
     */
    function getUserDemoStatus(address _user)
        external
        view
        returns (
            bool    hasStarted,
            uint256 tutorialsCompleted,
            uint256 totalTutorials,
            string  memory nextTutorial
        )
    {
        uint256 done = 0;
        string memory next = "";

        for (uint256 i = 0; i < availableTutorials.length; i++) {
            if (completedTutorials[_user][availableTutorials[i]]) {
                done++;
            } else if (bytes(next).length == 0) {
                next = availableTutorials[i];
            }
        }

        if (bytes(next).length == 0) next = "all_completed";

        return (hasUsedDemo[_user], done, availableTutorials.length, next);
    }

    /**
     * @notice Aggregate demo analytics.
     */
    function getDemoStats()
        external
        view
        returns (
            uint256 totalUsers,
            uint256 totalTutorialsCompleted,
            uint256 averageCompletionPct
        )
    {
        uint256 userCount      = 0;
        uint256 totalCompletions = 0;

        for (uint256 i = 0; i < _depositors.length; i++) {
            address u = _depositors[i];
            if (!hasUsedDemo[u]) continue;

            userCount++;
            for (uint256 j = 0; j < availableTutorials.length; j++) {
                if (completedTutorials[u][availableTutorials[j]]) {
                    totalCompletions++;
                }
            }
        }

        uint256 avg = (userCount > 0 && availableTutorials.length > 0)
            ? (totalCompletions * 100) / (userCount * availableTutorials.length)
            : 0;

        return (userCount, totalCompletions, avg);
    }

    // ============ Admin Configuration ============

    function setDemoCredits(uint256 _amount)
        external
        onlyRole(VAULT_ADMIN_ROLE)
    {
        demoCredits = _amount;
    }

    function setDemoMode(bool _enabled)
        external
        onlyRole(VAULT_ADMIN_ROLE)
    {
        demoMode = _enabled;
    }

    function addTutorial(string memory _tutorial)
        external
        onlyRole(VAULT_ADMIN_ROLE)
    {
        availableTutorials.push(_tutorial);
    }

    // ============ Receive ETH (for demo credits) ============

    receive() external payable {}
}