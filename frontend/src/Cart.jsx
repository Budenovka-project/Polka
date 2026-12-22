import { useState } from 'react'
import { Trash2 } from 'lucide-react'
import {
  api,
  money,
  go,
  useMarket,
  useLoad,
  useAction,
  ErrorBox,
  Empty,
  Heading,
  Loading,
  NumberControl,
  Photo,
} from './shared'
import { addressText } from './Account'

function StoreCart({ items, points }) {
  const { refreshCart, changeCart, cartBusy, me } = useMarket()
  const seller = items[0].seller_id
  const [pointId, setPointId] = useState(null)
  const { busy, run, error } = useAction()
  const total = items.reduce((sum, i) => sum + Math.round(i.price * 100) * i.quantity, 0) / 100
  const invalid = items.some((i) => !i.is_active || i.quantity > i.available)
  function checkout(e) {
    e.preventDefault()
    if (!pointId || cartBusy || invalid) return
    run(async () => {
      const { id: aid } = await api('/addresses', 'POST', { point_id: pointId })
      const key = 'polka.checkout.' + me.id + '.' + seller
      const fingerprint = JSON.stringify([aid, items.map((i) => [i.product_id, i.quantity, i.price])])
      const pending = JSON.parse(sessionStorage.getItem(key) || 'null')
      const request_id = pending?.fingerprint === fingerprint ? pending.request_id : crypto.randomUUID()
      sessionStorage.setItem(key, JSON.stringify({ fingerprint, request_id }))
      const order = await api('/orders', 'POST', { seller_id: seller, address_id: aid, request_id })
      sessionStorage.removeItem(key)
      go('/order/' + order.id)
      await refreshCart()
    })
  }
  return (
    <div className="columns">
      <section className="panel">
        <h2>{items[0].store_name}</h2>
        {items.map((i) => (
          <div className="cartRow" key={i.product_id}>
            <div className="mini">
              <Photo product={i} />
            </div>
            <div className="grow">
              <a href={'#/product/' + i.product_id}>{i.title}</a>
              <p className="muted">{money(i.price)} за шт.</p>
              {(!i.is_active || i.quantity > i.available) && (
                <small className="danger">Доступно {i.is_active ? i.available : 0} шт.</small>
              )}
            </div>
            <NumberControl item={i} />
            <strong>{money(i.subtotal)}</strong>
            <button
              className="icon"
              aria-label="Убрать товар"
              disabled={cartBusy || busy}
              onClick={() => changeCart(i.product_id, 0)}
            >
              <Trash2 size={18} />
            </button>
          </div>
        ))}
      </section>
      <form className="panel stack" onSubmit={checkout}>
        <h2>Оформление заказа</h2>
        <fieldset className="deliveryPoints" disabled={busy}>
          <legend>Выберите адрес доставки</legend>
          {points.map((point) => (
            <label key={point.id} className={pointId === point.id ? 'chosen' : ''}>
              <input
                type="radio"
                name="point_id"
                value={point.id}
                required
                checked={pointId === point.id}
                onChange={() => setPointId(point.id)}
              />
              {addressText(point)}
            </label>
          ))}
        </fieldset>
        <div className="split">
          <span>При получении</span>
          <strong>{money(total)}</strong>
        </div>
        <ErrorBox message={error} />
        <button className="primary" disabled={!pointId || busy || cartBusy || invalid}>
          Оформить заказ
        </button>
      </form>
    </div>
  )
}

export function Cart() {
  const { cart } = useMarket()
  const points = useLoad(cart.length ? '/delivery-points' : null)
  const groups = new Map()
  for (const i of cart) {
    if (!groups.has(i.seller_id)) groups.set(i.seller_id, [])
    groups.get(i.seller_id).push(i)
  }
  return (
    <>
      <Heading>Корзина</Heading>
      {groups.size > 1 && (
        <p className="notice">Товары каждого магазина оформляются отдельным заказом.</p>
      )}
      {!cart.length ? (
        <Empty title="Корзина пока пуста" />
      ) : !points.data ? (
        <Loading resource={points} />
      ) : (
        Array.from(groups, ([id, items]) => (
          <StoreCart key={id} items={items} points={points.data} />
        ))
      )}
    </>
  )
}
