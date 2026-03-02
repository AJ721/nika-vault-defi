const { buildModule } = require("@nomicfoundation/hardhat-ignition/modules");
const FractionalVaultModule = require("./FractionalVaultModule");

module.exports = buildModule("FinanceModule", (m) => {
  const { vault } = m.useModule(FractionalVaultModule);

  const treasury = m.contract("NikaTreasury", [vault]);
  const yieldVault = m.contract("YieldVault", [vault, treasury]);

  return { treasury, yieldVault };
});