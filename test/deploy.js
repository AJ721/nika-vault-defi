const hre = require("hardhat");

async function main() {
  console.log("🚀 Deploying Universal Fractionalization Vault System...\n");

  // Get deployer
  const [deployer] = await hre.ethers.getSigners();
  console.log("Deploying with account:", deployer.address);
  console.log("Account balance:", (await deployer.provider.getBalance(deployer.address)).toString());
  console.log();

  // 1. Deploy QuadraticGovernance
  console.log("📜 Deploying QuadraticGovernance...");
  const QuadraticGovernance = await hre.ethers.getContractFactory("QuadraticGovernance");
  const governance = await QuadraticGovernance.deploy();
  await governance.waitForDeployment();
  const governanceAddress = await governance.getAddress();
  console.log("✅ QuadraticGovernance deployed to:", governanceAddress);
  console.log();

  // 2. Deploy FractionalVault
  console.log("🏦 Deploying FractionalVault...");
  const FractionalVault = await hre.ethers.getContractFactory("FractionalVault");
  const vault = await FractionalVault.deploy(governanceAddress);
  await vault.waitForDeployment();
  const vaultAddress = await vault.getAddress();
  console.log("✅ FractionalVault deployed to:", vaultAddress);
  console.log();

  // 3. Deploy ERC721Adapter
  console.log("🎨 Deploying ERC721Adapter...");
  const ERC721Adapter = await hre.ethers.getContractFactory("ERC721Adapter");
  const erc721Adapter = await ERC721Adapter.deploy();
  await erc721Adapter.waitForDeployment();
  const erc721AdapterAddress = await erc721Adapter.getAddress();
  console.log("✅ ERC721Adapter deployed to:", erc721AdapterAddress);
  console.log();

  // 4. Deploy ERC1155Adapter
  console.log("🎮 Deploying ERC1155Adapter...");
  const ERC1155Adapter = await hre.ethers.getContractFactory("ERC1155Adapter");
  const erc1155Adapter = await ERC1155Adapter.deploy();
  await erc1155Adapter.waitForDeployment();
  const erc1155AdapterAddress = await erc1155Adapter.getAddress();
  console.log("✅ ERC1155Adapter deployed to:", erc1155AdapterAddress);
  console.log();

  // 5. Register Adapters
  console.log("🔗 Registering adapters with vault...");
  const tx1 = await vault.registerAdapter(erc721AdapterAddress);
  await tx1.wait();
  console.log("✅ ERC721Adapter registered");

  const tx2 = await vault.registerAdapter(erc1155AdapterAddress);
  await tx2.wait();
  console.log("✅ ERC1155Adapter registered");
  console.log();

  // Summary
  console.log("═══════════════════════════════════════════════════════");
  console.log("🎉 Deployment Complete!");
  console.log("═══════════════════════════════════════════════════════");
  console.log("FractionalVault:      ", vaultAddress);
  console.log("QuadraticGovernance: ", governanceAddress);
  console.log("ERC721Adapter:       ", erc721AdapterAddress);
  console.log("ERC1155Adapter:      ", erc1155AdapterAddress);
  console.log("═══════════════════════════════════════════════════════");
  console.log();

  // Save addresses to file
  const fs = require("fs");
  const addresses = {
    network: hre.network.name,
    FractionalVault: vaultAddress,
    QuadraticGovernance: governanceAddress,
    ERC721Adapter: erc721AdapterAddress,
    ERC1155Adapter: erc1155AdapterAddress,
    deployer: deployer.address,
    timestamp: new Date().toISOString()
  };

  fs.writeFileSync(
    `deployment-${hre.network.name}.json`,
    JSON.stringify(addresses, null, 2)
  );
  console.log(`📝 Deployment addresses saved to deployment-${hre.network.name}.json`);
  console.log();

  // Verification instructions
  if (hre.network.name !== "hardhat" && hre.network.name !== "localhost") {
    console.log("📋 To verify contracts on Etherscan, run:");
    console.log(`npx hardhat verify --network ${hre.network.name} ${governanceAddress}`);
    console.log(`npx hardhat verify --network ${hre.network.name} ${vaultAddress} ${governanceAddress}`);
    console.log(`npx hardhat verify --network ${hre.network.name} ${erc721AdapterAddress}`);
    console.log(`npx hardhat verify --network ${hre.network.name} ${erc1155AdapterAddress}`);
  }
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });
