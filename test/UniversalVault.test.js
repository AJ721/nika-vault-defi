const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("Universal Fractionalization Vault", function () {
  let vault, governance, erc721Adapter, erc1155Adapter;
  let mockNFT;
  let owner, user1, user2, user3;

  beforeEach(async function () {
    [owner, user1, user2, user3] = await ethers.getSigners();

    // Deploy Governance
    const QuadraticGovernance = await ethers.getContractFactory("QuadraticGovernance");
    governance = await QuadraticGovernance.deploy();

    // Deploy Vault
    const FractionalVault = await ethers.getContractFactory("FractionalVault");
    vault = await FractionalVault.deploy(await governance.getAddress());

    // Deploy Adapters
    const ERC721Adapter = await ethers.getContractFactory("ERC721Adapter");
    erc721Adapter = await ERC721Adapter.deploy();

    const ERC1155Adapter = await ethers.getContractFactory("ERC1155Adapter");
    erc1155Adapter = await ERC1155Adapter.deploy();

    // Register Adapters
    await vault.registerAdapter(await erc721Adapter.getAddress());
    await vault.registerAdapter(await erc1155Adapter.getAddress());

    // Deploy Mock NFT for testing
    const MockERC721 = await ethers.getContractFactory("MockERC721");
    mockNFT = await MockERC721.deploy("Test NFT", "TNFT");
    await mockNFT.mint(owner.address, 1);
  });

  describe("Vault Creation", function () {
    it("Should create a vault and mint fraction tokens", async function () {
      // Approve NFT
      await mockNFT.approve(await vault.getAddress(), 1);

      // Create vault
      const fractionSupply = ethers.parseEther("10000");
      await vault.createVault(
        await mockNFT.getAddress(),
        1,
        await erc721Adapter.getAddress(),
        fractionSupply,
        "Fractional NFT #1",
        "fNFT1",
        "0x"
      );

      // Check vault was created
      const vaultInfo = await vault.getVault(0);
      expect(vaultInfo.curator).to.equal(owner.address);
      expect(vaultInfo.fractionSupply).to.equal(fractionSupply);

      // Check fractions were minted
      const fractionTokenAddr = await vault.getFractionToken(0);
      const FractionToken = await ethers.getContractFactory("FractionToken");
      const fractionToken = FractionToken.attach(fractionTokenAddr);
      
      expect(await fractionToken.balanceOf(owner.address)).to.equal(fractionSupply);
    });

    it("Should transfer NFT to vault", async function () {
      await mockNFT.approve(await vault.getAddress(), 1);
      
      await vault.createVault(
        await mockNFT.getAddress(),
        1,
        await erc721Adapter.getAddress(),
        0,
        "Fractional NFT #1",
        "fNFT1",
        "0x"
      );

      // NFT should be owned by vault
      expect(await mockNFT.ownerOf(1)).to.equal(await vault.getAddress());
    });
  });

  describe("Quadratic Voting", function () {
    let fractionToken;
    const buyoutPrice = ethers.parseEther("100");

    beforeEach(async function () {
      // Create vault
      await mockNFT.approve(await vault.getAddress(), 1);
      await vault.createVault(
        await mockNFT.getAddress(),
        1,
        await erc721Adapter.getAddress(),
        ethers.parseEther("10000"),
        "Fractional NFT #1",
        "fNFT1",
        "0x"
      );

      const fractionTokenAddr = await vault.getFractionToken(0);
      const FractionToken = await ethers.getContractFactory("FractionToken");
      fractionToken = FractionToken.attach(fractionTokenAddr);

      // Distribute fractions
      await fractionToken.transfer(user1.address, ethers.parseEther("3000"));
      await fractionToken.transfer(user2.address, ethers.parseEther("2000"));
    });

    it("Should create buyout proposal", async function () {
      await governance.connect(user3).createBuyoutProposal(
        0,
        buyoutPrice,
        await fractionToken.getAddress(),
        { value: buyoutPrice }
      );

      const proposal = await governance.getProposal(0, 0);
      expect(proposal.proposer).to.equal(user3.address);
      expect(proposal.buyoutPrice).to.equal(buyoutPrice);
    });

    it("Should calculate quadratic voting cost correctly", async function () {
      // 5 votes should cost 25 tokens
      const votes = 5;
      const cost = await governance.calculateVoteCost(votes);
      expect(cost).to.equal(25);

      // 10 votes should cost 100 tokens
      const votes2 = 10;
      const cost2 = await governance.calculateVoteCost(votes2);
      expect(cost2).to.equal(100);
    });

    it("Should allow voting with quadratic cost", async function () {
      // Create proposal
      await governance.connect(user3).createBuyoutProposal(
        0,
        buyoutPrice,
        await fractionToken.getAddress(),
        { value: buyoutPrice }
      );

      // User1 votes with 10 votes (costs 100 tokens)
      await fractionToken.connect(user1).approve(await governance.getAddress(), 100);
      await governance.connect(user1).vote(
        0,
        0,
        10,
        true,
        await fractionToken.getAddress()
      );

      // Check vote was recorded
      const voteRecord = await governance.getVoteRecord(0, 0, user1.address);
      expect(voteRecord.votesUsed).to.equal(10);
      expect(voteRecord.tokensLocked).to.equal(100);
      expect(voteRecord.support).to.equal(true);
    });

    it("Should prevent double voting", async function () {
      await governance.connect(user3).createBuyoutProposal(
        0,
        buyoutPrice,
        await fractionToken.getAddress(),
        { value: buyoutPrice }
      );

      // First vote
      await fractionToken.connect(user1).approve(await governance.getAddress(), 100);
      await governance.connect(user1).vote(0, 0, 10, true, await fractionToken.getAddress());

      // Try to vote again
      await expect(
        governance.connect(user1).vote(0, 0, 5, false, await fractionToken.getAddress())
      ).to.be.revertedWith("Governance: Already voted");
    });
  });

  describe("Redemption", function () {
    it("Should allow redemption when owning all fractions", async function () {
      // Create vault
      await mockNFT.approve(await vault.getAddress(), 1);
      const fractionSupply = ethers.parseEther("10000");
      await vault.createVault(
        await mockNFT.getAddress(),
        1,
        await erc721Adapter.getAddress(),
        fractionSupply,
        "Fractional NFT #1",
        "fNFT1",
        "0x"
      );

      // Owner has all fractions, can redeem
      await vault.redeemFractions(0);

      // Check NFT returned
      expect(await mockNFT.ownerOf(1)).to.equal(owner.address);

      // Check vault state
      const vaultInfo = await vault.getVault(0);
      expect(vaultInfo.state).to.equal(1); // Closed
    });

    it("Should prevent redemption without all fractions", async function () {
      await mockNFT.approve(await vault.getAddress(), 1);
      await vault.createVault(
        await mockNFT.getAddress(),
        1,
        await erc721Adapter.getAddress(),
        ethers.parseEther("10000"),
        "Fractional NFT #1",
        "fNFT1",
        "0x"
      );

      const fractionTokenAddr = await vault.getFractionToken(0);
      const FractionToken = await ethers.getContractFactory("FractionToken");
      const fractionToken = FractionToken.attach(fractionTokenAddr);

      // Transfer some fractions away
      await fractionToken.transfer(user1.address, ethers.parseEther("1000"));

      // Try to redeem
      await expect(vault.redeemFractions(0)).to.be.revertedWith(
        "Vault: Must own all fractions"
      );
    });
  });
});

// Mock ERC721 for testing
const MockERC721Code = `
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";

contract MockERC721 is ERC721 {
    constructor(string memory name, string memory symbol) ERC721(name, symbol) {}
    
    function mint(address to, uint256 tokenId) external {
        _mint(to, tokenId);
    }
}
`;
