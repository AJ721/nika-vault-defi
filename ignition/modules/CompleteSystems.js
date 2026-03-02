const { buildModule } = require("@nomicfoundation/hardhat-ignition/modules");

module.exports = buildModule("CompleteSystemModule", (m) => {
  // 1. Deploy the Quadratic Brain (Library)
  const governanceLogic = m.library("GovernanceLogic");

  // 2. Setup Vault Parameters
  const passport = m.getParameter("passport", "0x0000000000000000000000000000000000000000");
  const adminAddress = m.getParameter("adminAddress");

  // 3. Deploy FractionalVault (Linking the Library here!)
  const vault = m.contract("FractionalVault", [
    "Nika Fractional Assets", 
    "NIKA", 
    passport, 
    7500n, // minScore
    5000n  // penalty
  ], {
    libraries: {
      GovernanceLogic: governanceLogic,
    },
  });

  // 4. Deploy Adapters (Passing the vault address into the constructor)
  const erc721Adapter = m.contract("ERC721Adapter", [vault]);
  const erc1155Adapter = m.contract("ERC1155Adapter", [vault]);

  // 5. Deploy Treasury
  const treasury = m.contract("NikaTreasury", [vault]);

  // 6. Deploy Yield & Demo Vaults
  const yieldVault = m.contract("YieldVault", [vault, treasury]);
  const demoVault = m.contract("DemoVault", [vault]);

  return {
    vault,
    erc721Adapter,
    erc1155Adapter,
    treasury,
    yieldVault,
    demoVault
  };
});