# PerpHook Frontend

A modern React frontend for the PerpHook perpetual trading system built on Uniswap v4.

## Features

- **Wallet Integration**: Connect with popular Web3 wallets via RainbowKit
- **Trading Interface**: Open long/short positions with customizable leverage
- **Position Management**: View and manage all open positions
- **Portfolio Analytics**: Track performance, PnL, and trading statistics
- **Real-time Updates**: Live price feeds and position updates
- **Risk Management**: Clear liquidation prices and margin requirements

## Tech Stack

- **Next.js 14** - React framework with App Router
- **TypeScript** - Type safety and better development experience
- **Tailwind CSS** - Utility-first CSS framework for styling
- **Wagmi v2** - React hooks for Ethereum
- **RainbowKit** - Wallet connection and management
- **Ethers.js v6** - Ethereum library for smart contract interaction

## Getting Started

### Prerequisites

- Node.js 18+ and npm/yarn
- Web3 wallet (MetaMask, WalletConnect, etc.)

### Installation

1. Clone the repository:
```bash
git clone <repository-url>
cd perp-hook/frontend
```

2. Install dependencies:
```bash
npm install
# or
yarn install
```

3. Set up environment variables:
```bash
cp .env.example .env.local
```

Edit `.env.local` with your configuration:
```env
NEXT_PUBLIC_WALLET_CONNECT_PROJECT_ID=your_project_id
NEXT_PUBLIC_RPC_URL=your_rpc_url
NEXT_PUBLIC_CHAIN_ID=11155111
```

4. Start the development server:
```bash
npm run dev
# or
yarn dev
```

5. Open [http://localhost:3000](http://localhost:3000) in your browser.

## Project Structure

```
frontend/
├── src/
│   ├── app/                 # Next.js app router pages
│   ├── components/          # React components
│   │   ├── TradingInterface.tsx    # Position opening interface
│   │   ├── PositionManager.tsx     # Open positions management
│   │   └── Portfolio.tsx           # Portfolio analytics
│   ├── hooks/              # Custom React hooks
│   ├── utils/              # Utility functions
│   └── types/              # TypeScript type definitions
├── public/                 # Static assets
└── package.json
```

## Components

### TradingInterface
- Long/Short position selection
- Collateral amount input
- Leverage slider (1x - 50x)
- Position size and fee calculations
- Risk warnings and confirmations

### PositionManager
- Table view of all open positions
- Real-time PnL updates
- Position closure functionality
- Liquidation price monitoring
- Portfolio totals summary

### Portfolio
- Performance overview cards
- Trading history table
- Risk metrics and statistics
- Funding payments tracking
- Win rate and performance analytics

## Smart Contract Integration

The frontend interacts with the PerpHook smart contracts:

- **PerpHook.sol** - Main perpetual trading contract
- **OracleAggregator.sol** - Multi-oracle price feeds
- **InsuranceFund.sol** - Liquidation coverage
- **LiquidationEngine.sol** - Automated liquidations

### Key Functions

```typescript
// Open a new position
const openPosition = async (
  isLong: boolean,
  collateral: bigint,
  leverage: number,
  collateralToken: string
) => {
  // Contract interaction logic
}

// Close existing position
const closePosition = async (positionId: bigint) => {
  // Contract interaction logic
}

// Get user positions
const getUserPositions = async (userAddress: string) => {
  // Contract read logic
}
```

## Development

### Code Style

- Use TypeScript for all components
- Follow React best practices
- Use Tailwind CSS classes for styling
- Implement proper error handling
- Add loading states for async operations

### Testing

```bash
npm run test
# or
yarn test
```

### Building for Production

```bash
npm run build
npm run start
```

## Environment Variables

Required environment variables:

- `NEXT_PUBLIC_WALLET_CONNECT_PROJECT_ID` - WalletConnect project ID
- `NEXT_PUBLIC_RPC_URL` - Ethereum RPC endpoint
- `NEXT_PUBLIC_CHAIN_ID` - Chain ID (1 for mainnet, 11155111 for Sepolia)

Optional:
- `NEXT_PUBLIC_PERP_HOOK_ADDRESS` - Deployed PerpHook contract address
- `NEXT_PUBLIC_ORACLE_ADDRESS` - Oracle aggregator contract address

## Features in Development

- [ ] Real-time WebSocket price feeds
- [ ] Advanced charting with TradingView
- [ ] Mobile-responsive design improvements
- [ ] Notification system for liquidations
- [ ] Historical analytics and reporting
- [ ] Social trading features

## Contributing

1. Fork the repository
2. Create a feature branch: `git checkout -b feature/your-feature`
3. Commit changes: `git commit -am 'Add some feature'`
4. Push to the branch: `git push origin feature/your-feature`
5. Submit a pull request

## License

MIT License - see LICENSE file for details.

## Support

For support and questions:
- Create an issue on GitHub
- Join our Discord community
- Check the documentation

---

**⚠️ Risk Warning**: This is a demonstration application for a hackathon. Do not use with real funds. Perpetual trading involves significant risk of loss.