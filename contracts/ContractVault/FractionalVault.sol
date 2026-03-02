// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Votes.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Snapshot.sol";
import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "@openzeppelin/contracts/token/ERC1155/IERC1155.sol";
import "@openzeppelin/contracts/token/ERC721/utils/ERC721Holder.sol";
import "@openzeppelin/contracts/token/ERC1155/utils/ERC1155Holder.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/AccessControlEnumerable.sol";
import "./IGitcoinPassportDecoder.sol";
import "./IAssetAdapter.sol";
import "./Libraries/GovernanceLogic.sol";

contract FractionalVault is
    ERC20,
    ERC20Permit,
    ERC20Snapshot,  // ✅ must come before ERC20Votes in the C3 chain
    ERC20Votes,
    ERC721Holder,
    ERC1155Holder,
    ReentrancyGuard,
    AccessControlEnumerable
{
    // ============ Roles ============

    bytes32 public constant VAULT_ADMIN_ROLE = keccak256("VAULT_ADMIN_ROLE");
    bytes32 public constant OPERATOR_ROLE    = keccak256("OPERATOR_ROLE");

    // ============ Enums ============

    enum VaultStatus {
        Active,
        Paused,
        Voting,
        BoughtOut
    }

    enum AssetType {
        ERC721,
        ERC1155
    }

    // ============ Structs ============

    struct Asset {
        address contractAddress;
        uint256 tokenId;
        AssetType assetType;
        uint256 amount;
    }

    struct BuyoutProposal {
        address proposer;
        uint256 price;
        uint256 snapshotId;
        uint256 votingDeadline;
        uint256 yesVotes;
        uint256 noVotes;
        uint256 totalSupplyAtSnapshot;
        mapping(address => bool)    hasVoted;
        mapping(address => uint256) votePower;
    }

    // ============ State Variables ============

    VaultStatus public vaultStatus;

    Asset[] public assets;
    BuyoutProposal public currentProposal;

    IAssetAdapter public assetAdapter;

    IGitcoinPassportDecoder public gitcoinPassport;
    uint256 public minimumPassportScore;
    uint256 public unverifiedVotingPenalty;

    uint256 public createdAt;
    bool    public hasActiveProposal;

    uint256 public constant VOTING_PERIOD     = 7 days;
    uint256 public constant QUORUM_PERCENTAGE = 51;
    uint256 public constant BASIS_POINTS      = 10000;

    // ============ Events ============

    event AssetDeposited(
        address indexed contractAddress,
        uint256 tokenId,
        AssetType assetType,
        uint256 amount,
        address indexed depositor
    );
    event FractionsMinted(address indexed to, uint256 amount);
    event BuyoutProposed(
        address indexed proposer,
        uint256 price,
        uint256 snapshotId,
        uint256 deadline
    );
    event VoteCast(
        address indexed voter,
        bool support,
        uint256 quadraticVotingPower,
        bool isVerified
    );
    event BuyoutExecuted(address indexed buyer, uint256 price);
    event BuyoutFailed(uint256 yesVotes, uint256 noVotes);
    event BuyoutRefunded(address indexed proposer, uint256 amount);
    event PassportConfigUpdated(
        address indexed passport,
        uint256 minScore,
        uint256 penalty
    );
    event UserActivity(address indexed user, string action, uint256 timestamp);
    event VaultPaused(address indexed by);
    event VaultUnpaused(address indexed by);

    // ============ Modifiers ============

    modifier onlyInStatus(VaultStatus _status) {
        require(vaultStatus == _status, "Invalid vault status");
        _;
    }

    modifier noActiveProposal() {
        require(!hasActiveProposal, "Active proposal exists");
        _;
    }

    modifier recordActivity(string memory actionName) {
        emit UserActivity(msg.sender, actionName, block.timestamp);
        _;
    }

    // ============ Constructor ============

    constructor(
        string memory _name,
        string memory _symbol,
        address _gitcoinPassport,
        uint256 _minimumPassportScore,
        uint256 _unverifiedPenalty,
        address _adapterAddress
    ) ERC20(_name, _symbol) ERC20Permit(_name) {
        require(_gitcoinPassport   != address(0), "Invalid passport address");
        require(_adapterAddress    != address(0), "Invalid adapter address");
        require(_unverifiedPenalty <= BASIS_POINTS, "Invalid penalty");

        gitcoinPassport         = IGitcoinPassportDecoder(_gitcoinPassport);
        minimumPassportScore    = _minimumPassportScore;
        unverifiedVotingPenalty = _unverifiedPenalty;
        assetAdapter            = IAssetAdapter(_adapterAddress);
        vaultStatus             = VaultStatus.Active;
        createdAt               = block.timestamp;

        _setRoleAdmin(OPERATOR_ROLE,    DEFAULT_ADMIN_ROLE);
        _setRoleAdmin(VAULT_ADMIN_ROLE, DEFAULT_ADMIN_ROLE);
        _grantRole(DEFAULT_ADMIN_ROLE,  msg.sender);
        _grantRole(VAULT_ADMIN_ROLE,    msg.sender);
        _grantRole(OPERATOR_ROLE,       msg.sender);
    }

    // ============ Interface Support ============

    // ✅ ERC1155Holder and AccessControlEnumerable both define supportsInterface
    // ✅ ERC721Holder does NOT define supportsInterface — do NOT include it here
    function supportsInterface(bytes4 interfaceId)
        public
        view
        override(ERC1155Holder, AccessControlEnumerable)
        returns (bool)
    {
        return super.supportsInterface(interfaceId);
    }

    // ============ OZ v4.9.3 Override Chain ============

    // ✅ ERC20Snapshot hooks _beforeTokenTransfer; ERC20Votes does NOT in v4.9.3
    function _beforeTokenTransfer(
        address from,
        address to,
        uint256 amount
    ) internal override(ERC20, ERC20Snapshot) {
        super._beforeTokenTransfer(from, to, amount);
    }

    // ✅ ERC20Votes hooks _afterTokenTransfer to update vote checkpoints
    function _afterTokenTransfer(
        address from,
        address to,
        uint256 amount
    ) internal override(ERC20, ERC20Votes) {
        super._afterTokenTransfer(from, to, amount);
    }

    function _mint(
        address to,
        uint256 amount
    ) internal override(ERC20, ERC20Votes) {
        super._mint(to, amount);
    }

    function _burn(
        address account,
        uint256 amount
    ) internal override(ERC20, ERC20Votes) {
        super._burn(account, amount);
    }

    // ============ Deposit Functions ============

    function depositERC721(
        address _nftContract,
        uint256 _tokenId,
        uint256 _fractionsToMint
    )
        external
        onlyInStatus(VaultStatus.Active)
        nonReentrant
        recordActivity("depositERC721")
    {
        require(_nftContract     != address(0), "Invalid contract");
        require(_fractionsToMint >  0,          "Must mint fractions");

        assetAdapter.depositAsset(_nftContract, _tokenId, 1, msg.sender);

        assets.push(Asset({
            contractAddress: _nftContract,
            tokenId:         _tokenId,
            assetType:       AssetType.ERC721,
            amount:          1
        }));

        _mint(msg.sender, _fractionsToMint * 10 ** decimals());

        emit AssetDeposited(_nftContract, _tokenId, AssetType.ERC721, 1, msg.sender);
        emit FractionsMinted(msg.sender, _fractionsToMint);
    }

    function depositERC1155(
        address _nftContract,
        uint256 _tokenId,
        uint256 _amount,
        uint256 _fractionsToMint
    )
        external
        onlyInStatus(VaultStatus.Active)
        nonReentrant
        recordActivity("depositERC1155")
    {
        require(_nftContract     != address(0), "Invalid contract");
        require(_amount          >  0,          "Amount must be > 0");
        require(_fractionsToMint >  0,          "Must mint fractions");

        assetAdapter.depositAsset(_nftContract, _tokenId, _amount, msg.sender);

        assets.push(Asset({
            contractAddress: _nftContract,
            tokenId:         _tokenId,
            assetType:       AssetType.ERC1155,
            amount:          _amount
        }));

        _mint(msg.sender, _fractionsToMint * 10 ** decimals());

        emit AssetDeposited(_nftContract, _tokenId, AssetType.ERC1155, _amount, msg.sender);
        emit FractionsMinted(msg.sender, _fractionsToMint);
    }

    // ============ Buyout & Governance ============

    function proposeBuyout(uint256 _price)
        external
        payable
        onlyInStatus(VaultStatus.Active)
        noActiveProposal
        nonReentrant
    {
        require(msg.value == _price, "Must send exact price");
        require(_price    >  0,      "Price must be > 0");
        require(totalSupply() > 0,   "No fractions exist");

        uint256 snapshotId = _snapshot();

        delete currentProposal;
        currentProposal.proposer              = msg.sender;
        currentProposal.price                 = _price;
        currentProposal.snapshotId            = snapshotId;
        currentProposal.votingDeadline        = block.timestamp + VOTING_PERIOD;
        currentProposal.yesVotes              = 0;
        currentProposal.noVotes               = 0;
        currentProposal.totalSupplyAtSnapshot = totalSupplyAt(snapshotId);

        vaultStatus       = VaultStatus.Voting;
        hasActiveProposal = true;

        emit BuyoutProposed(
            msg.sender,
            _price,
            snapshotId,
            currentProposal.votingDeadline
        );
    }

    function vote(bool _support)
        external
        nonReentrant
        onlyInStatus(VaultStatus.Voting)
    {
        require(hasActiveProposal, "No active proposal");
        require(
            block.timestamp <= currentProposal.votingDeadline,
            "Voting ended"
        );
        require(!currentProposal.hasVoted[msg.sender], "Already voted");

        uint256 snapshotBalance = balanceOfAt(
            msg.sender,
            currentProposal.snapshotId
        );
        require(snapshotBalance > 0, "No voting power at snapshot");

        (bool isVerified, ) = _checkPassportVerification(msg.sender);

        // ✅ 3-param overload — matches the FractionalVault call site
        uint256 votingPower = GovernanceLogic.calculateQuadraticVotingPower(
            snapshotBalance,
            isVerified,
            unverifiedVotingPenalty
        );
        require(votingPower > 0, "Insufficient voting power");

        currentProposal.hasVoted[msg.sender]  = true;
        currentProposal.votePower[msg.sender] = votingPower;

        if (_support) {
            currentProposal.yesVotes += votingPower;
        } else {
            currentProposal.noVotes += votingPower;
        }

        emit VoteCast(msg.sender, _support, votingPower, isVerified);
    }

    function executeBuyout()
        external
        nonReentrant
        onlyInStatus(VaultStatus.Voting)
    {
        require(hasActiveProposal, "No active proposal");
        require(
            block.timestamp > currentProposal.votingDeadline,
            "Voting still in progress"
        );

        // ✅ calculateTotalQuadraticPower now exists in GovernanceLogic
        uint256 totalQuadraticPower = GovernanceLogic.calculateTotalQuadraticPower(
            currentProposal.totalSupplyAtSnapshot
        );

        // ✅ checkQuorum now exists in GovernanceLogic
        bool passed = GovernanceLogic.checkQuorum(
            currentProposal.yesVotes,
            currentProposal.noVotes,
            totalQuadraticPower,
            QUORUM_PERCENTAGE
        );

        // CEI — state cleared BEFORE any external calls
        hasActiveProposal = false;

        if (passed) {
            vaultStatus = VaultStatus.BoughtOut;

            address buyer = currentProposal.proposer;
            uint256 price = currentProposal.price;

            emit BuyoutExecuted(buyer, price);

            _transferAllAssets(buyer);

        } else {
            vaultStatus = VaultStatus.Active;

            address proposer     = currentProposal.proposer;
            uint256 refundAmount = currentProposal.price;
            uint256 yesVotes     = currentProposal.yesVotes;
            uint256 noVotes      = currentProposal.noVotes;

            delete currentProposal;

            emit BuyoutFailed(yesVotes, noVotes);
            emit BuyoutRefunded(proposer, refundAmount);

            (bool success, ) = proposer.call{value: refundAmount}("");
            require(success, "Refund failed");
        }
    }

    function rejectProposal()
        external
        nonReentrant
        onlyInStatus(VaultStatus.Voting)
    {
        require(hasActiveProposal, "No active proposal");
        require(
            block.timestamp > currentProposal.votingDeadline,
            "Voting still active"
        );
        require(
            currentProposal.noVotes >= currentProposal.yesVotes,
            "Proposal passed - use executeBuyout"
        );

        address proposer     = currentProposal.proposer;
        uint256 refundAmount = currentProposal.price;
        uint256 yesVotes     = currentProposal.yesVotes;
        uint256 noVotes      = currentProposal.noVotes;

        hasActiveProposal = false;
        vaultStatus       = VaultStatus.Active;
        delete currentProposal;

        emit BuyoutFailed(yesVotes, noVotes);
        emit BuyoutRefunded(proposer, refundAmount);

        (bool success, ) = proposer.call{value: refundAmount}("");
        require(success, "Refund failed");
    }

    function claimProceeds()
        external
        nonReentrant
        onlyInStatus(VaultStatus.BoughtOut)
    {
        uint256 balance = balanceOf(msg.sender);
        require(balance > 0, "No fractions to claim");

        uint256 totalAtSnapshot = currentProposal.totalSupplyAtSnapshot;
        require(totalAtSnapshot > 0, "Invalid snapshot");

        uint256 proceeds = (currentProposal.price * balance) / totalAtSnapshot;
        require(proceeds > 0, "Proceeds too small");

        // CEI
        _burn(msg.sender, balance);

        (bool success, ) = msg.sender.call{value: proceeds}("");
        require(success, "Transfer failed");
    }

    // ============ Internal Functions ============

    function _transferAllAssets(address _to) internal {
        for (uint256 i = 0; i < assets.length; i++) {
            Asset memory asset = assets[i];

            assetAdapter.withdrawAsset(
                asset.contractAddress,
                asset.tokenId,
                asset.amount,
                address(this),
                _to
            );
        }
    }

    function _checkPassportVerification(address _user)
        internal
        view
        returns (bool isVerified, uint256 score)
    {
        try gitcoinPassport.getScore(_user) returns (uint256 userScore) {
            score      = userScore;
            isVerified = userScore >= minimumPassportScore;
        } catch {
            score      = 0;
            isVerified = false;
        }
    }

    // ============ Admin Functions ============

    function updatePassportConfig(
        address _passport,
        uint256 _minScore,
        uint256 _penalty
    ) external onlyRole(VAULT_ADMIN_ROLE) {
        require(_passport != address(0), "Invalid passport");
        require(_penalty  <= BASIS_POINTS, "Invalid penalty");

        gitcoinPassport         = IGitcoinPassportDecoder(_passport);
        minimumPassportScore    = _minScore;
        unverifiedVotingPenalty = _penalty;

        emit PassportConfigUpdated(_passport, _minScore, _penalty);
    }

    function pauseVault()
        external
        onlyRole(VAULT_ADMIN_ROLE)
        onlyInStatus(VaultStatus.Active)
    {
        vaultStatus = VaultStatus.Paused;
        emit VaultPaused(msg.sender);
    }

    function unpauseVault()
        external
        onlyRole(VAULT_ADMIN_ROLE)
        onlyInStatus(VaultStatus.Paused)
    {
        vaultStatus = VaultStatus.Active;
        emit VaultUnpaused(msg.sender);
    }

    function setAssetAdapter(address _newAdapter)
        external
        onlyRole(DEFAULT_ADMIN_ROLE)
    {
        require(_newAdapter != address(0), "Invalid adapter");
        assetAdapter = IAssetAdapter(_newAdapter);
    }

    // ============ View Functions ============

    function getAssetCount() external view returns (uint256) {
        return assets.length;
    }

    function getAsset(uint256 _index)
        external
        view
        returns (
            address contractAddress,
            uint256 tokenId,
            AssetType assetType,
            uint256 amount
        )
    {
        require(_index < assets.length, "Invalid index");
        Asset memory asset = assets[_index];
        return (
            asset.contractAddress,
            asset.tokenId,
            asset.assetType,
            asset.amount
        );
    }

    function getProposalDetails()
        external
        view
        returns (
            address proposer,
            uint256 price,
            uint256 snapshotId,
            uint256 deadline,
            uint256 yesVotes,
            uint256 noVotes,
            uint256 totalSupplyAtSnapshot
        )
    {
        return (
            currentProposal.proposer,
            currentProposal.price,
            currentProposal.snapshotId,
            currentProposal.votingDeadline,
            currentProposal.yesVotes,
            currentProposal.noVotes,
            currentProposal.totalSupplyAtSnapshot
        );
    }

    function hasVoted(address _voter) external view returns (bool) {
        return currentProposal.hasVoted[_voter];
    }

    function getVotePower(address _voter) external view returns (uint256) {
        return currentProposal.votePower[_voter];
    }

    function checkVerificationStatus(address _user)
        external
        view
        returns (bool isVerified, uint256 score)
    {
        return _checkPassportVerification(_user);
    }

    function getHealthScore(address _user) public view returns (uint256) {
        try gitcoinPassport.getScore(_user) returns (uint256 rawScore) {
            return rawScore / 10000;
        } catch {
            return 0;
        }
    }

    // ============ Receive ETH ============

    receive() external payable {}
}
