'use client'

import { useState } from 'react'

const mockTradingHistory = [
  {
    id: 1,
    date: '2024-02-14 10:30:00',
    pair: 'ETH/USDC',
    side: 'Long',
    action: 'Opened',
    size: '$10,000',
    price: '$2,345.67',
    pnl: null,
    status: 'Open'
  },
  {
    id: 2,
    date: '2024-02-14 08:15:00',
    pair: 'BTC/USDC',
    side: 'Short',
    action: 'Closed',
    size: '$7,500',
    price: '$45,234.12',
    pnl: '+$156.80',
    status: 'Closed'
  },
  {
    id: 3,
    date: '2024-02-13 16:45:00',
    pair: 'ETH/USDC',
    side: 'Long',
    action: 'Liquidated',
    size: '$3,000',
    price: '$2,287.45',
    pnl: '-$298.50',
    status: 'Liquidated'
  }
]

export default function Portfolio() {
  const [activeTab, setActiveTab] = useState<'overview' | 'history'>('overview')

  const getActionColor = (action: string) => {
    switch (action.toLowerCase()) {
      case 'opened':
        return 'bg-blue-100 text-blue-800'
      case 'closed':
        return 'bg-green-100 text-green-800'
      case 'liquidated':
        return 'bg-red-100 text-red-800'
      default:
        return 'bg-gray-100 text-gray-800'
    }
  }

  const getSideColor = (side: string) => {
    return side.toLowerCase() === 'long' 
      ? 'text-green-600 font-semibold' 
      : 'text-red-600 font-semibold'
  }

  const getPnlColor = (pnl: string | null) => {
    if (!pnl) return 'text-gray-500'
    return pnl.startsWith('+') 
      ? 'text-green-600 font-semibold' 
      : 'text-red-600 font-semibold'
  }

  return (
    <div className="space-y-6">
      {/* Portfolio Overview Cards */}
      <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-6">
        <div className="bg-white p-6 rounded-lg shadow">
          <div className="flex items-center">
            <div className="p-3 rounded-full bg-blue-100 text-blue-600">
              💰
            </div>
            <div className="ml-4">
              <p className="text-sm font-medium text-gray-500">Portfolio Value</p>
              <p className="text-2xl font-semibold text-gray-900">$8,234.56</p>
            </div>
          </div>
        </div>

        <div className="bg-white p-6 rounded-lg shadow">
          <div className="flex items-center">
            <div className="p-3 rounded-full bg-green-100 text-green-600">
              📈
            </div>
            <div className="ml-4">
              <p className="text-sm font-medium text-gray-500">Total PnL</p>
              <p className="text-2xl font-semibold text-green-600">+$1,234.78</p>
            </div>
          </div>
        </div>

        <div className="bg-white p-6 rounded-lg shadow">
          <div className="flex items-center">
            <div className="p-3 rounded-full bg-purple-100 text-purple-600">
              🏆
            </div>
            <div className="ml-4">
              <p className="text-sm font-medium text-gray-500">Win Rate</p>
              <p className="text-2xl font-semibold text-gray-900">68.5%</p>
            </div>
          </div>
        </div>

        <div className="bg-white p-6 rounded-lg shadow">
          <div className="flex items-center">
            <div className="p-3 rounded-full bg-orange-100 text-orange-600">
              📊
            </div>
            <div className="ml-4">
              <p className="text-sm font-medium text-gray-500">Total Trades</p>
              <p className="text-2xl font-semibold text-gray-900">47</p>
            </div>
          </div>
        </div>
      </div>

      {/* Tab Navigation */}
      <div className="bg-white rounded-lg shadow">
        <div className="border-b border-gray-200">
          <nav className="flex space-x-8 px-6">
            {[
              { id: 'overview', label: 'Overview' },
              { id: 'history', label: 'Trading History' }
            ].map((tab) => (
              <button
                key={tab.id}
                onClick={() => setActiveTab(tab.id as any)}
                className={`py-4 px-1 border-b-2 font-medium text-sm ${
                  activeTab === tab.id
                    ? 'border-blue-500 text-blue-600'
                    : 'border-transparent text-gray-500 hover:text-gray-700'
                }`}
              >
                {tab.label}
              </button>
            ))}
          </nav>
        </div>

        <div className="p-6">
          {activeTab === 'overview' && (
            <div className="space-y-6">
              {/* Performance Chart Placeholder */}
              <div className="bg-gray-50 rounded-lg p-8 text-center">
                <div className="text-gray-400 text-4xl mb-4">📈</div>
                <h3 className="text-lg font-medium text-gray-900 mb-2">
                  Portfolio Performance Chart
                </h3>
                <p className="text-gray-500">
                  Interactive chart showing portfolio value over time would be displayed here.
                </p>
              </div>

              {/* Statistics Grid */}
              <div className="grid grid-cols-1 md:grid-cols-3 gap-6">
                <div className="bg-gray-50 p-4 rounded-lg">
                  <h4 className="font-medium text-gray-900 mb-3">Trading Stats</h4>
                  <div className="space-y-2 text-sm">
                    <div className="flex justify-between">
                      <span className="text-gray-500">Total Volume</span>
                      <span className="font-mono">$125,430</span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-gray-500">Avg Position Size</span>
                      <span className="font-mono">$5,234</span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-gray-500">Largest Win</span>
                      <span className="font-mono text-green-600">+$456.78</span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-gray-500">Largest Loss</span>
                      <span className="font-mono text-red-600">-$298.50</span>
                    </div>
                  </div>
                </div>

                <div className="bg-gray-50 p-4 rounded-lg">
                  <h4 className="font-medium text-gray-900 mb-3">Risk Metrics</h4>
                  <div className="space-y-2 text-sm">
                    <div className="flex justify-between">
                      <span className="text-gray-500">Max Drawdown</span>
                      <span className="font-mono">-5.2%</span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-gray-500">Sharpe Ratio</span>
                      <span className="font-mono">1.45</span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-gray-500">Avg Leverage</span>
                      <span className="font-mono">8.3x</span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-gray-500">Risk Score</span>
                      <span className="font-mono text-yellow-600">Medium</span>
                    </div>
                  </div>
                </div>

                <div className="bg-gray-50 p-4 rounded-lg">
                  <h4 className="font-medium text-gray-900 mb-3">Funding & Fees</h4>
                  <div className="space-y-2 text-sm">
                    <div className="flex justify-between">
                      <span className="text-gray-500">Funding Paid</span>
                      <span className="font-mono text-red-600">-$45.67</span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-gray-500">Funding Received</span>
                      <span className="font-mono text-green-600">+$23.45</span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-gray-500">Trading Fees</span>
                      <span className="font-mono text-red-600">-$156.78</span>
                    </div>
                    <div className="flex justify-between">
                      <span className="text-gray-500">Net Funding</span>
                      <span className="font-mono text-red-600">-$178.00</span>
                    </div>
                  </div>
                </div>
              </div>
            </div>
          )}

          {activeTab === 'history' && (
            <div className="overflow-x-auto">
              <table className="min-w-full divide-y divide-gray-200">
                <thead className="bg-gray-50">
                  <tr>
                    <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                      Date & Time
                    </th>
                    <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                      Position
                    </th>
                    <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                      Action
                    </th>
                    <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                      Size
                    </th>
                    <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                      Price
                    </th>
                    <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                      PnL
                    </th>
                  </tr>
                </thead>
                <tbody className="bg-white divide-y divide-gray-200">
                  {mockTradingHistory.map((trade) => (
                    <tr key={trade.id} className="hover:bg-gray-50">
                      <td className="px-6 py-4 whitespace-nowrap text-sm text-gray-900 font-mono">
                        {trade.date}
                      </td>
                      <td className="px-6 py-4 whitespace-nowrap">
                        <div>
                          <div className="text-sm font-medium text-gray-900">
                            {trade.pair}
                          </div>
                          <div className={`text-sm ${getSideColor(trade.side)}`}>
                            {trade.side}
                          </div>
                        </div>
                      </td>
                      <td className="px-6 py-4 whitespace-nowrap">
                        <span className={`inline-flex px-2 py-1 text-xs font-semibold rounded-full ${getActionColor(trade.action)}`}>
                          {trade.action}
                        </span>
                      </td>
                      <td className="px-6 py-4 whitespace-nowrap text-sm text-gray-900 font-mono">
                        {trade.size}
                      </td>
                      <td className="px-6 py-4 whitespace-nowrap text-sm text-gray-900 font-mono">
                        {trade.price}
                      </td>
                      <td className="px-6 py-4 whitespace-nowrap">
                        <div className={`text-sm font-mono ${getPnlColor(trade.pnl)}`}>
                          {trade.pnl || 'Open'}
                        </div>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </div>
      </div>
    </div>
  )
}