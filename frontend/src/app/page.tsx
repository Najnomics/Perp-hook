'use client'

import { useState } from 'react'
import { ConnectButton } from '@rainbow-me/rainbowkit'
import { useAccount } from 'wagmi'
import PositionManager from '../components/PositionManager'
import TradingInterface from '../components/TradingInterface'
import Portfolio from '../components/Portfolio'

export default function HomePage() {
  const { address, isConnected } = useAccount()
  const [activeTab, setActiveTab] = useState<'trade' | 'positions' | 'portfolio'>('trade')

  return (
    <div className="min-h-screen bg-gray-50">
      {/* Header */}
      <header className="bg-white shadow-sm border-b">
        <div className="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
          <div className="flex justify-between items-center py-4">
            <div className="flex items-center space-x-8">
              <h1 className="text-2xl font-bold text-gray-900">
                PerpHook
              </h1>
              <p className="text-gray-500">
                Perpetual Swaps on Uniswap v4
              </p>
            </div>
            <ConnectButton />
          </div>
        </div>
      </header>

      {/* Main Content */}
      <main className="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 py-8">
        {!isConnected ? (
          <div className="text-center py-20">
            <div className="max-w-md mx-auto">
              <h2 className="text-3xl font-bold text-gray-900 mb-4">
                Welcome to PerpHook
              </h2>
              <p className="text-gray-600 mb-8">
                Trade perpetual positions directly on Uniswap v4 with advanced features
                like automated liquidations, funding rates, and insurance coverage.
              </p>
              <div className="bg-blue-50 p-6 rounded-lg mb-8">
                <h3 className="font-semibold text-blue-900 mb-3">Features:</h3>
                <ul className="text-blue-700 space-y-2 text-left">
                  <li>• Up to 50x leverage on supported pairs</li>
                  <li>• Automated liquidation protection</li>
                  <li>• Multi-oracle price feeds</li>
                  <li>• Funding rate optimization</li>
                  <li>• Insurance fund coverage</li>
                </ul>
              </div>
              <ConnectButton />
            </div>
          </div>
        ) : (
          <>
            {/* Navigation Tabs */}
            <div className="mb-8">
              <nav className="flex space-x-8">
                {[
                  { id: 'trade', label: 'Trade', icon: '📈' },
                  { id: 'positions', label: 'Positions', icon: '📊' },
                  { id: 'portfolio', label: 'Portfolio', icon: '💼' }
                ].map((tab) => (
                  <button
                    key={tab.id}
                    onClick={() => setActiveTab(tab.id as any)}
                    className={`flex items-center space-x-2 px-4 py-2 rounded-lg font-medium transition-colors ${
                      activeTab === tab.id
                        ? 'bg-blue-100 text-blue-700'
                        : 'text-gray-500 hover:text-gray-700'
                    }`}
                  >
                    <span>{tab.icon}</span>
                    <span>{tab.label}</span>
                  </button>
                ))}
              </nav>
            </div>

            {/* Tab Content */}
            <div className="grid grid-cols-1 lg:grid-cols-12 gap-8">
              {activeTab === 'trade' && (
                <>
                  <div className="lg:col-span-8">
                    <TradingInterface />
                  </div>
                  <div className="lg:col-span-4">
                    <div className="space-y-6">
                      <div className="bg-white p-6 rounded-lg shadow">
                        <h3 className="text-lg font-semibold mb-4">Market Info</h3>
                        <div className="space-y-3 text-sm">
                          <div className="flex justify-between">
                            <span className="text-gray-500">ETH/USDC Price</span>
                            <span className="font-mono">$2,345.67</span>
                          </div>
                          <div className="flex justify-between">
                            <span className="text-gray-500">24h Change</span>
                            <span className="text-green-600">+2.34%</span>
                          </div>
                          <div className="flex justify-between">
                            <span className="text-gray-500">Funding Rate</span>
                            <span className="font-mono">0.0123%</span>
                          </div>
                          <div className="flex justify-between">
                            <span className="text-gray-500">Open Interest</span>
                            <span className="font-mono">$1.2M</span>
                          </div>
                        </div>
                      </div>
                    </div>
                  </div>
                </>
              )}

              {activeTab === 'positions' && (
                <div className="lg:col-span-12">
                  <PositionManager />
                </div>
              )}

              {activeTab === 'portfolio' && (
                <div className="lg:col-span-12">
                  <Portfolio />
                </div>
              )}
            </div>
          </>
        )}
      </main>

      {/* Footer */}
      <footer className="bg-white border-t mt-20">
        <div className="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 py-8">
          <div className="text-center text-gray-500">
            <p>PerpHook - Built on Uniswap v4 | Hackathon Demo</p>
            <p className="text-sm mt-2">⚠️ This is a demo application. Use with testnet tokens only.</p>
          </div>
        </div>
      </footer>
    </div>
  )
}